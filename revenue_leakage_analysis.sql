-- =====================================================================
-- Revenue Leakage & Customer Attrition Cost Analysis
-- PostgreSQL 18 | Dataset: Online Retail II (UCI), 1,067,371 rows
-- Run top to bottom, but import the CSV after step 1 (see the note there).
-- =====================================================================


-- ---------------------------------------------------------------------
-- 1. STAGING TABLE
-- Every column is text so the raw file loads without type errors.
-- MANUAL STEP after creating it: in pgAdmin, right-click raw_transactions
-- -> Import/Export Data -> Import, Header ON, Delimiter comma.
-- Columns load by position, so the CSV header names do not need to match.
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS raw_transactions (
    invoice_no      VARCHAR(20),
    stock_code      VARCHAR(20),
    description     VARCHAR(255),
    quantity        VARCHAR(20),
    invoice_date    VARCHAR(30),
    unit_price      VARCHAR(20),
    customer_id     VARCHAR(20),
    country         VARCHAR(50)
);


-- ---------------------------------------------------------------------
-- 2. PROFILE THE RAW DATA (read-only checks before cleaning)
-- Expected: total_rows 1,067,371 and null_customer_id 243,007 (22.77%).
-- cancelled_with_positive_quantity should be 0, which confirms that the
-- quantity > 0 filter in step 3 also removes every cancelled invoice.
-- ---------------------------------------------------------------------
SELECT 'total_rows' AS check_name, COUNT(*) AS result
FROM raw_transactions
UNION ALL
SELECT 'null_customer_id', COUNT(*)
FROM raw_transactions
WHERE customer_id IS NULL OR customer_id = ''
UNION ALL
SELECT 'cancelled_invoices', COUNT(*)
FROM raw_transactions
WHERE invoice_no LIKE 'C%'
UNION ALL
SELECT 'zero_or_negative_quantity', COUNT(*)
FROM raw_transactions
WHERE CAST(quantity AS NUMERIC) <= 0
UNION ALL
SELECT 'cancelled_with_positive_quantity', COUNT(*)
FROM raw_transactions
WHERE invoice_no LIKE 'C%' AND CAST(quantity AS NUMERIC) > 0;

-- Date range of the data (dates are ISO text, so MIN/MAX sort correctly)
SELECT MIN(invoice_date) AS first_invoice,
       MAX(invoice_date) AS last_invoice
FROM raw_transactions;


-- ---------------------------------------------------------------------
-- 3. CLEAN THE DATA -> transactions_clean
-- Removes rows with no customer ID and rows with zero or negative
-- quantity or price. Cancelled invoices carry negative quantities, so
-- they are removed by the same filter (is_cancelled is therefore always 0).
-- Customer IDs are stored as text like '13085.0', so the decimal part is
-- split off before casting to integer.
-- Expected result: 805,531 rows.
-- ---------------------------------------------------------------------
DROP TABLE IF EXISTS transactions_clean;

CREATE TABLE transactions_clean AS
SELECT
    invoice_no,
    stock_code,
    description,
    CAST(quantity AS NUMERIC)                    AS quantity,
    CAST(invoice_date AS DATE)                   AS invoice_date,
    CAST(unit_price AS NUMERIC(10,2))            AS unit_price,
    CAST(SPLIT_PART(customer_id, '.', 1) AS INT) AS customer_id,
    country,
    CASE WHEN invoice_no LIKE 'C%' THEN 1 ELSE 0 END AS is_cancelled
FROM raw_transactions
WHERE customer_id IS NOT NULL AND customer_id <> ''
  AND CAST(quantity AS NUMERIC) > 0
  AND CAST(unit_price AS NUMERIC(10,2)) > 0;


-- ---------------------------------------------------------------------
-- 4. CUSTOMER METRICS (RFM) -> customer_rfm
-- One row per customer. recency_days = days between the customer's last
-- order and the latest invoice date in the data (DATE minus DATE gives
-- whole days). frequency = number of orders. monetary_value = total spend.
-- Expected result: 5,878 customers.
-- ---------------------------------------------------------------------
DROP TABLE IF EXISTS customer_rfm;

CREATE TABLE customer_rfm AS
SELECT
    customer_id,
    MAX(invoice_date)                                                    AS last_purchase_date,
    (SELECT MAX(invoice_date) FROM transactions_clean) - MAX(invoice_date) AS recency_days,
    COUNT(DISTINCT invoice_no)                                           AS frequency,
    SUM(quantity * unit_price)                                           AS monetary_value,
    AVG(unit_price)                                                      AS avg_unit_price
FROM transactions_clean
GROUP BY customer_id;


-- ---------------------------------------------------------------------
-- 5. ATTRITION FLAG
-- 5a. Look at the recency distribution before setting the cutoffs.
-- ---------------------------------------------------------------------
SELECT
    PERCENTILE_CONT(0.5)  WITHIN GROUP (ORDER BY recency_days) AS median_recency,
    PERCENTILE_CONT(0.75) WITHIN GROUP (ORDER BY recency_days) AS p75_recency,
    PERCENTILE_CONT(0.9)  WITHIN GROUP (ORDER BY recency_days) AS p90_recency
FROM customer_rfm;

-- 5b. Flag each customer. Active: 0-45 days, At Risk: 46-90, Churned: over 90.
ALTER TABLE customer_rfm ADD COLUMN attrition_flag VARCHAR(20);

UPDATE customer_rfm
SET attrition_flag = CASE
    WHEN recency_days > 90 THEN 'Churned'
    WHEN recency_days BETWEEN 46 AND 90 THEN 'At Risk'
    ELSE 'Active'
END;


-- ---------------------------------------------------------------------
-- 6. REFERENCE PRICE PER PRODUCT -> item_reference_price
-- The data has no discount field, so each product's median unit price is
-- used as the reference price for the discount proxy.
-- ---------------------------------------------------------------------
DROP TABLE IF EXISTS item_reference_price;

CREATE TABLE item_reference_price AS
SELECT stock_code,
       PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY unit_price) AS median_price
FROM transactions_clean
GROUP BY stock_code;


-- ---------------------------------------------------------------------
-- 7. DISCOUNT EXPOSURE PER CUSTOMER -> customer_discount_exposure
-- A purchase counts as discounted when its unit price is below the
-- product's median price. Discount depth per purchase is capped at
-- +/-100% before averaging, because a few extreme prices otherwise
-- distorted the averages (one customer showed -498% before the cap).
-- Expected result: 5,878 customers (same as customer_rfm).
-- ---------------------------------------------------------------------
DROP TABLE IF EXISTS customer_discount_exposure;

CREATE TABLE customer_discount_exposure AS
SELECT
    t.customer_id,
    AVG(CASE WHEN t.unit_price < r.median_price THEN 1.0 ELSE 0.0 END) AS pct_purchases_discounted,
    AVG(
        GREATEST(LEAST((r.median_price - t.unit_price) / NULLIF(r.median_price, 0), 1), -1)
    ) AS avg_discount_pct
FROM transactions_clean t
JOIN item_reference_price r ON t.stock_code = r.stock_code
GROUP BY t.customer_id;


-- ---------------------------------------------------------------------
-- 8. ANALYSIS QUERIES
-- 8a. Revenue at risk by attrition status
-- Expected: Active 70.44%, At Risk 10.01%, Churned 19.55% of revenue.
-- ---------------------------------------------------------------------
SELECT
    attrition_flag,
    COUNT(*)                                                       AS customer_count,
    SUM(monetary_value)                                            AS total_revenue,
    SUM(monetary_value) * 100.0 / SUM(SUM(monetary_value)) OVER () AS pct_of_total_revenue
FROM customer_rfm
GROUP BY attrition_flag;

-- 8b. Revenue concentration: cumulative share of revenue by customer rank
SELECT
    customer_id,
    monetary_value,
    SUM(monetary_value) OVER (ORDER BY monetary_value DESC) * 100.0
        / SUM(monetary_value) OVER ()                         AS cumulative_pct_revenue,
    ROW_NUMBER() OVER (ORDER BY monetary_value DESC) * 100.0
        / COUNT(*) OVER ()                                    AS cumulative_pct_customers
FROM customer_rfm
ORDER BY monetary_value DESC;

-- 8c. Retention by discount cohort (matches the Discount Effectiveness page)
-- Expected pct_active: Never 18.48, Rarely 46.76, Often 37.07.
SELECT
    CASE
        WHEN d.pct_purchases_discounted = 0   THEN '1. Never discounted'
        WHEN d.pct_purchases_discounted <= 0.1 THEN '2. Rarely (up to 10%)'
        ELSE '3. Often (over 10%)'
    END                                                          AS discount_cohort,
    COUNT(*)                                                     AS customers,
    ROUND(AVG(r.frequency), 2)                                   AS avg_orders,
    ROUND(AVG(r.recency_days), 2)                                AS avg_days_since_last_order,
    ROUND(100.0 * COUNT(*) FILTER (WHERE r.attrition_flag = 'Active') / COUNT(*), 2) AS pct_active
FROM customer_rfm r
JOIN customer_discount_exposure d ON r.customer_id = d.customer_id
GROUP BY 1
ORDER BY 1;


-- ---------------------------------------------------------------------
-- 9. VERIFY THE BUILD (compare with the expected counts)
-- ---------------------------------------------------------------------
SELECT 'raw_transactions' AS table_name, COUNT(*) AS row_count FROM raw_transactions        -- expect 1,067,371
UNION ALL
SELECT 'transactions_clean', COUNT(*) FROM transactions_clean                                -- expect 805,531
UNION ALL
SELECT 'customer_rfm', COUNT(*) FROM customer_rfm                                            -- expect 5,878
UNION ALL
SELECT 'customer_discount_exposure', COUNT(*) FROM customer_discount_exposure;               -- expect 5,878
