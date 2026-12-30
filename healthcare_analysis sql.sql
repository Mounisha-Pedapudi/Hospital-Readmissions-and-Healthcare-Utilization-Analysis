
-- 1. DATA INSPECTION

SELECT * FROM hospital_general LIMIT 10;
SELECT * FROM hospital_readmissions LIMIT 10;
SELECT * FROM medicare_inpatient LIMIT 10;

-- 2. COUNT TOTAL RECORDS
SELECT 'hospital_general' AS dataset, COUNT(*) AS records
FROM hospital_general
UNION ALL
SELECT 'hospital_readmissions', COUNT(*)
FROM hospital_readmissions
UNION ALL
SELECT 'medicare_inpatient', COUNT(*)
FROM medicare_inpatient;

-- 3. CHECK MISSING HOSPITAL IDs

SELECT COUNT(*) AS missing_ids
FROM hospital_general
WHERE facility_id IS NULL OR TRIM(facility_id) = '';

SELECT COUNT(*) AS missing_ids
FROM hospital_readmissions
WHERE facility_id IS NULL OR TRIM(facility_id) = '';

SELECT COUNT(*) AS missing_ids
FROM medicare_inpatient
WHERE provider_ccn IS NULL OR TRIM(provider_ccn) = '';

-- 4. CHECK DUPLICATES

SELECT facility_id, COUNT(*)
FROM hospital_general
GROUP BY facility_id
HAVING COUNT(*) > 1;

SELECT facility_id, measure_name, start_date, end_date, COUNT(*)
FROM hospital_readmissions
GROUP BY facility_id, measure_name, start_date, end_date
HAVING COUNT(*) > 1;

SELECT provider_ccn, drg_code, COUNT(*)
FROM medicare_inpatient
GROUP BY provider_ccn, drg_code
HAVING COUNT(*) > 1;

-- 5. CLEAN HOSPITAL GENERAL DATA

CREATE OR REPLACE VIEW clean_hospitals AS
SELECT DISTINCT
    LPAD(TRIM(facility_id), 6, '0') AS hospital_id,
    TRIM(facility_name) AS hospital_name,
    TRIM(city) AS city,
    UPPER(TRIM(state)) AS state,
    hospital_type,
    hospital_ownership,
    emergency_services,
    CASE WHEN TRIM(hospital_rating) ~ '^[1-5]$'
         THEN TRIM(hospital_rating)::INTEGER
    END AS hospital_rating
FROM hospital_general
WHERE TRIM(facility_id) ~ '^[0-9]{1,6}$';

-- 6. CLEAN READMISSIONS DATA

CREATE OR REPLACE VIEW clean_readmissions AS
SELECT DISTINCT
    LPAD(TRIM(facility_id), 6, '0') AS hospital_id,
    measure_name,
    start_date,
    end_date,
    CASE WHEN TRIM(number_of_discharges) ~ '^[0-9]+$'
         THEN TRIM(number_of_discharges)::BIGINT
    END AS discharges,
    CASE WHEN TRIM(number_of_readmissions) ~ '^[0-9]+$'
         THEN TRIM(number_of_readmissions)::BIGINT
    END AS readmissions,
    CASE WHEN TRIM(excess_readmission_ratio) ~ '^[0-9]+(\.[0-9]+)?$'
         THEN TRIM(excess_readmission_ratio)::NUMERIC
    END AS readmission_ratio
FROM hospital_readmissions
WHERE TRIM(facility_id) ~ '^[0-9]{1,6}$';

-- 7. CLEAN MEDICARE INPATIENT DATA

CREATE OR REPLACE VIEW clean_inpatient AS
SELECT DISTINCT
    LPAD(TRIM(provider_ccn), 6, '0') AS hospital_id,
    drg_code,
    drg_description,
    CASE WHEN TRIM(total_discharges) ~ '^[0-9]+$'
         THEN TRIM(total_discharges)::BIGINT
    END AS total_discharges,
    CASE WHEN TRIM(average_covered_charges) ~ '^[0-9]+(\.[0-9]+)?$'
         THEN TRIM(average_covered_charges)::NUMERIC
    END AS average_charges,
    CASE WHEN TRIM(average_total_payments) ~ '^[0-9]+(\.[0-9]+)?$'
         THEN TRIM(average_total_payments)::NUMERIC
    END AS average_payments,
    CASE WHEN TRIM(average_medicare_payments) ~ '^[0-9]+(\.[0-9]+)?$'
         THEN TRIM(average_medicare_payments)::NUMERIC
    END AS medicare_payments
FROM medicare_inpatient
WHERE TRIM(provider_ccn) ~ '^[0-9]{1,6}$';

-- 8. CHECK MISSING VALUES AFTER CLEANING

SELECT COUNT(*) AS missing_ratings
FROM clean_hospitals
WHERE hospital_rating IS NULL;

SELECT COUNT(*) AS missing_readmissions
FROM clean_readmissions
WHERE readmissions IS NULL;

SELECT COUNT(*) AS missing_payments
FROM clean_inpatient
WHERE average_payments IS NULL;

-- 9. VALIDATE HOSPITAL IDs

SELECT DISTINCT r.hospital_id
FROM clean_readmissions r
LEFT JOIN clean_hospitals h
ON r.hospital_id = h.hospital_id
WHERE h.hospital_id IS NULL;

SELECT DISTINCT i.hospital_id
FROM clean_inpatient i
LEFT JOIN clean_hospitals h
ON i.hospital_id = h.hospital_id
WHERE h.hospital_id IS NULL;

-- 10. SUMMARIZE READMISSIONS BY HOSPITAL

CREATE OR REPLACE VIEW readmission_summary AS
SELECT hospital_id,
       AVG(readmission_ratio) AS avg_readmission_ratio,
       COUNT(readmission_ratio) AS reported_measures
FROM clean_readmissions
GROUP BY hospital_id;

-- 11. SUMMARIZE INPATIENT UTILIZATION

CREATE OR REPLACE VIEW inpatient_summary AS
SELECT hospital_id,
       SUM(total_discharges) AS total_discharges,
       SUM(average_payments * total_discharges)
       / NULLIF(SUM(total_discharges)
         FILTER (WHERE average_payments IS NOT NULL), 0)
       AS avg_payment,
       SUM(average_charges * total_discharges)
       / NULLIF(SUM(total_discharges)
         FILTER (WHERE average_charges IS NOT NULL), 0)
       AS avg_charge
FROM clean_inpatient
GROUP BY hospital_id;

-- 12. MERGE ALL THREE DATASETS

CREATE OR REPLACE VIEW healthcare_final AS
SELECT h.*,
       r.avg_readmission_ratio,
       r.reported_measures,
       i.total_discharges,
       i.avg_payment,
       i.avg_charge
FROM clean_hospitals h
LEFT JOIN readmission_summary r
ON h.hospital_id = r.hospital_id
LEFT JOIN inpatient_summary i
ON h.hospital_id = i.hospital_id;

-- 13. VERIFY FINAL DATASET

SELECT * FROM healthcare_final LIMIT 20;

SELECT COUNT(*) AS total_rows,
       COUNT(DISTINCT hospital_id) AS unique_hospitals
FROM healthcare_final;

-- 14. HOSPITALS BY STATE

SELECT state, COUNT(DISTINCT hospital_id) AS hospitals
FROM healthcare_final
GROUP BY state
ORDER BY hospitals DESC;

-- 15. HOSPITAL QUALITY RATINGS

SELECT hospital_rating, COUNT(DISTINCT hospital_id) AS hospitals
FROM healthcare_final
WHERE hospital_rating IS NOT NULL
GROUP BY hospital_rating
ORDER BY hospital_rating DESC;

-- 16. TOP 10 HOSPITALS BY READMISSION RATIO

SELECT hospital_name, state,
       ROUND(avg_readmission_ratio, 3) AS readmission_ratio
FROM healthcare_final
WHERE avg_readmission_ratio IS NOT NULL
ORDER BY avg_readmission_ratio DESC
LIMIT 10;

-- 17. READMISSION RATIO BY STATE

SELECT state,
       ROUND(AVG(avg_readmission_ratio), 3) AS avg_ratio
FROM healthcare_final
GROUP BY state
HAVING COUNT(avg_readmission_ratio) > 0
ORDER BY avg_ratio DESC;

-- 18. TOP 10 HOSPITALS BY UTILIZATION

SELECT hospital_name, state, total_discharges
FROM healthcare_final
WHERE total_discharges IS NOT NULL
ORDER BY total_discharges DESC
LIMIT 10;

-- 19. HEALTHCARE PAYMENTS BY STATE

SELECT state,
       ROUND(AVG(avg_payment), 2) AS avg_hospital_payment
FROM healthcare_final
GROUP BY state
HAVING COUNT(avg_payment) > 0
ORDER BY avg_hospital_payment DESC;

-- 20. HOSPITAL OWNERSHIP ANALYSIS

SELECT hospital_ownership,
       COUNT(DISTINCT hospital_id) AS hospitals,
       ROUND(AVG(hospital_rating), 2) AS avg_rating,
       ROUND(AVG(avg_readmission_ratio), 3) AS avg_ratio
FROM healthcare_final
GROUP BY hospital_ownership;

-- 21. FINAL DATA FOR POWER BI

SELECT * FROM healthcare_final;
-- 22. FINAL DATA VALIDATION

SELECT
    COUNT(*) AS total_records,
    COUNT(DISTINCT hospital_id) AS unique_hospitals,
    COUNT(*) - COUNT(DISTINCT hospital_id) AS duplicate_records
FROM healthcare_final;

-- 23. FINAL DATA COMPLETENESS

SELECT
    COUNT(*) AS total_hospitals,
    COUNT(hospital_rating) AS hospitals_with_rating,
    COUNT(avg_readmission_ratio) AS hospitals_with_readmission_data,
    COUNT(total_discharges) AS hospitals_with_inpatient_data,
    COUNT(avg_payment) AS hospitals_with_payment_data,
    COUNT(*) FILTER (
        WHERE hospital_rating IS NOT NULL
        AND avg_readmission_ratio IS NOT NULL
        AND total_discharges IS NOT NULL
    ) AS hospitals_with_all_three
FROM healthcare_final;
-- 24. DATA ACCURACY VALIDATION

SELECT *
FROM clean_readmissions
WHERE readmissions > discharges
   OR readmissions < 0
   OR discharges < 0
   OR readmission_ratio < 0;

SELECT *
FROM clean_inpatient
WHERE total_discharges <= 0
   OR average_payments < 0
   OR average_charges < 0
   OR medicare_payments < 0;
25. REPORTING PERIOD VALIDATION

SELECT start_date, end_date,
       COUNT(*) AS records
FROM clean_readmissions
GROUP BY start_date, end_date
ORDER BY start_date;

-- 26. DUPLICATE KEY VALIDATION

SELECT hospital_id, COUNT(*)
FROM clean_hospitals
GROUP BY hospital_id
HAVING COUNT(*) > 1;

SELECT hospital_id, measure_name,
       start_date, end_date, COUNT(*)
FROM clean_readmissions
GROUP BY hospital_id, measure_name,
         start_date, end_date
HAVING COUNT(*) > 1;

SELECT hospital_id, drg_code, COUNT(*)
FROM clean_inpatient
GROUP BY hospital_id, drg_code
HAVING COUNT(*) > 1;
-- 27. HEALTHCARE KPI SUMMARY

SELECT
    COUNT(DISTINCT hospital_id) AS total_hospitals,
    COUNT(DISTINCT state) AS total_states,
    ROUND(AVG(hospital_rating), 2) AS avg_hospital_rating,
    ROUND(AVG(avg_readmission_ratio), 3) AS avg_readmission_ratio,
    SUM(total_discharges) AS total_reported_discharges,
    ROUND(AVG(avg_payment), 2) AS avg_hospital_payment,
    ROUND(AVG(avg_charge), 2) AS avg_hospital_charge
FROM healthcare_final;

-- 28. CONDITION-SPECIFIC READMISSION ANALYSIS

SELECT
    measure_name,
    COUNT(DISTINCT hospital_id) AS hospitals,
    SUM(discharges) AS reported_discharges,
    SUM(readmissions) AS reported_readmissions,
    ROUND(AVG(readmission_ratio), 3) AS avg_ratio
FROM clean_readmissions
GROUP BY measure_name
HAVING COUNT(readmission_ratio) > 0
ORDER BY avg_ratio DESC;

-- 29. DRG UTILIZATION AND PAYMENT ANALYSIS

SELECT
    drg_code,
    drg_description,
    SUM(total_discharges) AS total_discharges,
    ROUND(
        SUM(average_payments * total_discharges)
        / NULLIF(
            SUM(total_discharges)
            FILTER (WHERE average_payments IS NOT NULL), 0
        ), 2
    ) AS weighted_avg_payment
FROM clean_inpatient
GROUP BY drg_code, drg_description
ORDER BY total_discharges DESC
LIMIT 10;