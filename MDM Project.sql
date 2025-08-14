-- Data Quality Assessment Queries --

-- Duplicate Accounts (Same Name + Location) --

SELECT a1.account_id, a1.account_name, a1.location, 
       a1.duns_number, a1.last_updated
FROM accounts a1
JOIN accounts a2 ON a1.account_name = a2.account_name 
                AND a1.location = a2.location
                AND a1.account_id != a2.account_id;
                
-- Identify Contacts with Missing Critical Data --

SELECT contact_id, first_name, last_name, account_id
FROM contacts
WHERE email IS NULL OR phone IS NULL;

--  Accounts Without DUNS Numbers --

SELECT account_id, account_name, industry
FROM accounts
WHERE duns_number IS NULL;

-- 1. DUPLICATE DETECTION
-- Find accounts with same name/location but different IDs (JD: "Perform changes upon discovery of duplicates")
SELECT a1.account_id AS duplicate_id, 
       a1.account_name, 
       a1.location AS headquarters,
       a1.duns_number,
       DATEDIFF(CURRENT_DATE, a1.last_updated) AS days_since_update
FROM accounts a1
INNER JOIN accounts a2 ON a1.account_name = a2.account_name 
                      AND a1.location = a2.location
                      AND a1.account_id != a2.account_id
WHERE a1.last_updated > '2023-01-01';

-- 2. CONTACT DATA COMPLETENESS (JD: "Research questionable companies")
SELECT c.contact_id,
       CONCAT(c.first_name, ' ', c.last_name) AS full_name,
       a.account_name,
       CASE WHEN c.email IS NULL THEN 'Missing Email' ELSE 'Valid' END AS email_status,
       CASE WHEN c.phone IS NULL THEN 'Missing Phone' ELSE 'Valid' END AS phone_status
FROM contacts c
JOIN accounts a ON c.account_id = a.account_id
WHERE c.email IS NULL OR c.phone IS NULL
ORDER BY a.account_name;

-- 3. ENTERPRISE HIERARCHY GAPS (JD: "Verify corporate hierarchies")
SELECT e.enterprise_id,
       e.enterprise_name,
       e.global_ultimate_duns,
       COUNT(a.account_id) AS child_accounts,
       SUM(CASE WHEN a.duns_number IS NULL THEN 1 ELSE 0 END) AS accounts_missing_duns
FROM enterprises e
LEFT JOIN accounts a ON e.enterprise_id = a.enterprise_id
GROUP BY e.enterprise_id, e.enterprise_name, e.global_ultimate_duns
HAVING global_ultimate_duns IS NULL OR accounts_missing_duns > 0;

-- 4. FIRMOGRAPHIC DATA QUALITY (JD: "Gather annual revenue, industry classifications")
SELECT account_id,
       account_name,
       industry,
       annual_revenue,
       CASE 
         WHEN annual_revenue IS NULL THEN 'CRITICAL'
         WHEN annual_revenue < 10000000 THEN 'LOW'
         ELSE 'VALID' 
       END AS revenue_status,
       employee_count
FROM accounts
WHERE industry IS NULL OR annual_revenue IS NULL OR employee_count IS NULL;

-- 5. SERVICE NOW TICKETING PRIORITIZATION (JD: "Experience with ticketing systems")
SELECT i.issue_id,
       i.issue_type,
       i.record_type,
       i.severity,
       DATEDIFF(CURRENT_DATE, i.created_date) AS days_open,
       CASE 
         WHEN i.record_type = 'Account' THEN a.account_name
         WHEN i.record_type = 'Contact' THEN CONCAT(c.first_name, ' ', c.last_name)
         ELSE e.enterprise_name
       END AS entity_name
FROM data_quality_issues i
LEFT JOIN accounts a ON i.record_id = a.account_id AND i.record_type = 'Account'
LEFT JOIN contacts c ON i.record_id = c.contact_id AND i.record_type = 'Contact'
LEFT JOIN enterprises e ON i.record_id = e.enterprise_id AND i.record_type = 'Enterprise'
WHERE i.status = 'Open'
ORDER BY i.severity DESC, days_open DESC;

-- 6. DATA SOURCE RELIABILITY ANALYSIS (JD: "Attention to detail and accuracy")
SELECT 
  data_source,
  COUNT(*) AS total_records,
  ROUND(SUM(CASE WHEN last_validated IS NULL THEN 1 ELSE 0 END) * 100.0 / COUNT(*), 1) AS unvalidated_pct,
  ROUND(SUM(CASE WHEN last_updated < DATE_SUB(CURRENT_DATE, INTERVAL 90 DAY) THEN 1 ELSE 0 END) * 100.0 / COUNT(*), 1) AS stale_data_pct
FROM contacts
GROUP BY data_source
UNION ALL
SELECT 
  data_source,
  COUNT(*),
  ROUND(SUM(CASE WHEN last_updated < DATE_SUB(CURRENT_DATE, INTERVAL 180 DAY) THEN 1 ELSE 0 END) * 100.0 / COUNT(*), 1),
  ROUND(SUM(CASE WHEN duns_number IS NULL THEN 1 ELSE 0 END) * 100.0 / COUNT(*), 1)
FROM accounts
GROUP BY data_source;

-- 7. MERGE CANDIDATE IDENTIFICATION (JD: "Resolve data-related issues")
WITH duplicate_accounts AS (
  SELECT 
    a1.account_id AS keep_id,
    a2.account_id AS merge_id,
    a1.account_name,
    a1.location,
    a1.last_updated AS keep_updated,
    a2.last_updated AS merge_updated
  FROM accounts a1
  JOIN accounts a2 ON a1.account_name = a2.account_name 
                   AND a1.location = a2.location
                   AND a1.account_id != a2.account_id
  WHERE a1.last_updated > a2.last_updated
)
SELECT * FROM duplicate_accounts
WHERE DATEDIFF(CURRENT_DATE, merge_updated) > 90;

-- 8. DECISION MAKER IDENTIFICATION (JD: "Basic understanding of Contacts, Accounts")
SELECT 
  c.contact_id,
  CONCAT(c.first_name, ' ', c.last_name) AS contact_name,
  c.job_title,
  a.account_name,
  e.enterprise_name,
  CASE 
    WHEN c.job_title LIKE '%Chief%' OR c.job_title LIKE '%Director%' THEN 'High'
    WHEN c.job_title LIKE '%Manager%' THEN 'Medium'
    ELSE 'Low' 
  END AS influence_level
FROM contacts c
JOIN accounts a ON c.account_id = a.account_id
LEFT JOIN enterprises e ON a.enterprise_id = e.enterprise_id
WHERE c.is_decision_maker = TRUE
ORDER BY influence_level DESC;

-- 9. DATA QUALITY KPI TRACKING (JD: "Maintaining overall data quality")
SELECT 
  'Accounts' AS domain,
  COUNT(*) AS total,
  SUM(CASE WHEN duns_number IS NOT NULL THEN 1 ELSE 0 END) AS with_duns,
  SUM(CASE WHEN annual_revenue IS NOT NULL THEN 1 ELSE 0 END) AS with_revenue,
  SUM(CASE WHEN industry IS NOT NULL THEN 1 ELSE 0 END) AS with_industry,
  ROUND((SUM(CASE WHEN duns_number IS NOT NULL AND annual_revenue IS NOT NULL AND industry IS NOT NULL THEN 1 ELSE 0 END) * 100.0 / COUNT(*)), 1) AS complete_pct
FROM accounts
UNION ALL
SELECT 
  'Contacts',
  COUNT(*),
  SUM(CASE WHEN email IS NOT NULL THEN 1 ELSE 0 END),
  SUM(CASE WHEN phone IS NOT NULL THEN 1 ELSE 0 END),
  SUM(CASE WHEN job_title IS NOT NULL THEN 1 ELSE 0 END),
  ROUND((SUM(CASE WHEN email IS NOT NULL AND phone IS NOT NULL AND job_title IS NOT NULL THEN 1 ELSE 0 END) * 100.0 / COUNT(*)), 1)
FROM contacts;

-- 10. ENTERPRISE RELATIONSHIP MAPPING (JD: "alignment between contacts & accounts")
SELECT 
  e.enterprise_id,
  e.enterprise_name,
  COUNT(DISTINCT a.account_id) AS child_accounts,
  COUNT(DISTINCT c.contact_id) AS total_contacts,
  SUM(CASE WHEN c.is_decision_maker = TRUE THEN 1 ELSE 0 END) AS decision_makers
FROM enterprises e
LEFT JOIN accounts a ON e.enterprise_id = a.enterprise_id
LEFT JOIN contacts c ON a.account_id = c.account_id
GROUP BY e.enterprise_id, e.enterprise_name
HAVING child_accounts = 0 OR total_contacts = 0;



