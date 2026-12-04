USE Fraud_Transaction_Analytics_DB;


/* =============================================================================
A. DATA UNDERSTANDING & DATA QUALITY
============================================================================= */

/* A1. Record counts */
SELECT 'customers' AS table_name, COUNT(*) AS record_count FROM customers
UNION ALL SELECT 'transactions', COUNT(*) FROM transactions
UNION ALL SELECT 'merchants', COUNT(*) FROM merchants
UNION ALL SELECT 'merchant_categories', COUNT(*) FROM merchant_categories
UNION ALL SELECT 'transaction_types', COUNT(*) FROM transaction_types
UNION ALL SELECT 'devices', COUNT(*) FROM devices
UNION ALL SELECT 'countries', COUNT(*) FROM countries
UNION ALL SELECT 'fraud_investigations', COUNT(*) FROM fraud_investigations;


/* A2. Transaction and investigation date ranges */
SELECT
    MIN(transaction_date) AS first_transaction_date,
    MAX(transaction_date) AS last_transaction_date
FROM transactions;

SELECT
    MIN(alert_date) AS first_alert_date,
    MAX(alert_date) AS last_alert_date
FROM fraud_investigations;


/* A3. Duplicate primary-key checks */
SELECT customer_id, COUNT(*) AS duplicate_count
FROM customers
GROUP BY customer_id
HAVING COUNT(*) > 1;

SELECT transaction_id, COUNT(*) AS duplicate_count
FROM transactions
GROUP BY transaction_id
HAVING COUNT(*) > 1;

SELECT merchant_id, COUNT(*) AS duplicate_count
FROM merchants
GROUP BY merchant_id
HAVING COUNT(*) > 1;

SELECT investigation_id, COUNT(*) AS duplicate_count
FROM fraud_investigations
GROUP BY investigation_id
HAVING COUNT(*) > 1;


/* A4. Missing-value check for transaction analytical fields */
SELECT
    SUM(transaction_id IS NULL OR transaction_id = '') AS missing_transaction_id,
    SUM(customer_id IS NULL OR customer_id = '') AS missing_customer_id,
    SUM(merchant_id IS NULL OR merchant_id = '') AS missing_merchant_id,
    SUM(type_id IS NULL OR type_id = '') AS missing_type_id,
    SUM(device_id IS NULL OR device_id = '') AS missing_device_id,
    SUM(transaction_date IS NULL) AS missing_transaction_date,
    SUM(transaction_time IS NULL) AS missing_transaction_time,
    SUM(amount_usd IS NULL) AS missing_amount,
    SUM(is_fraud IS NULL OR is_fraud = '') AS missing_fraud_label
FROM transactions;


/* A5. Foreign-key validation */
SELECT COUNT(*) AS invalid_customer_references
FROM transactions t
LEFT JOIN customers c ON t.customer_id = c.customer_id
WHERE c.customer_id IS NULL;

SELECT COUNT(*) AS invalid_merchant_references
FROM transactions t
LEFT JOIN merchants m ON t.merchant_id = m.merchant_id
WHERE m.merchant_id IS NULL;

SELECT COUNT(*) AS invalid_type_references
FROM transactions t
LEFT JOIN transaction_types tt ON t.type_id = tt.type_id
WHERE tt.type_id IS NULL;

SELECT COUNT(*) AS invalid_device_references
FROM transactions t
LEFT JOIN devices d ON t.device_id = d.device_id
WHERE d.device_id IS NULL;

SELECT COUNT(*) AS invalid_location_country_references
FROM transactions t
LEFT JOIN countries c ON t.location_country_code = c.country_code
WHERE c.country_code IS NULL;

SELECT COUNT(*) AS invalid_ip_country_references
FROM transactions t
LEFT JOIN countries c ON t.ip_country_code = c.country_code
WHERE c.country_code IS NULL;

SELECT COUNT(*) AS invalid_investigation_transaction_references
FROM fraud_investigations fi
LEFT JOIN transactions t ON fi.transaction_id = t.transaction_id
WHERE t.transaction_id IS NULL;


/* A6. Amount-quality checks */
SELECT
    SUM(amount_usd < 0) AS negative_amounts,
    SUM(amount_usd = 0) AS zero_amounts,
    MIN(amount_usd) AS minimum_amount,
    MAX(amount_usd) AS maximum_amount
FROM transactions;


/* =============================================================================
B. STAGE 1 — BASIC BUSINESS PROBLEMS
============================================================================= */


/* -----------------------------------------------------------------------------
1. How many transactions were processed during the analysis period?
----------------------------------------------------------------------------- */

SELECT COUNT(*) AS TotalTransactions
FROM transactions;

/*
Business Takeaway:
40,054 transactions form the baseline population for the fraud analysis.
*/


/* -----------------------------------------------------------------------------
2. What is the total transaction value and average transaction amount?
----------------------------------------------------------------------------- */

SELECT
    ROUND(SUM(amount_usd), 2) AS TotalTransactionValue_USD,
    ROUND(AVG(amount_usd), 2) AS AverageTransactionAmount_USD
FROM transactions;

/*
Business Takeaway:
The transaction population represents approximately $44.33M in activity, with
an average transaction size of approximately $1,106.70.
*/


/* -----------------------------------------------------------------------------
3. How are transactions distributed across transaction types?
----------------------------------------------------------------------------- */

SELECT
    tt.type_name AS TransactionType,
    COUNT(t.transaction_id) AS TransactionCount,
    ROUND(SUM(t.amount_usd), 2) AS TransactionValue_USD,
    ROUND(
        100.0 * COUNT(t.transaction_id)
        / SUM(COUNT(t.transaction_id)) OVER (),
        2
    ) AS VolumeShare_pct
FROM transactions t
JOIN transaction_types tt
    ON t.type_id = tt.type_id
GROUP BY tt.type_name
ORDER BY TransactionCount DESC;

/*
Business Takeaway:
The result establishes which transaction types dominate activity by count and
value; volume and value should be considered separately.
*/


/* -----------------------------------------------------------------------------
4. Which merchant categories account for the highest transaction volume
    and value?
----------------------------------------------------------------------------- */

SELECT
    mc.category_name AS MerchantCategory,
    COUNT(t.transaction_id) AS TransactionCount,
    ROUND(SUM(t.amount_usd), 2) AS TransactionValue_USD
FROM transactions t
JOIN merchants m
    ON t.merchant_id = m.merchant_id
JOIN merchant_categories mc
    ON m.category_id = mc.category_id
GROUP BY mc.category_name
ORDER BY TransactionCount DESC, TransactionValue_USD DESC;

/*
Business Takeaway:
Cash Advance is the largest category by transaction volume and also carries
the highest fraudulent exposure in later fraud-rate analysis.
*/


/* -----------------------------------------------------------------------------
5. Which countries generate the most transactions?
----------------------------------------------------------------------------- */

SELECT
    c.country_name,
    t.location_country_code,
    COUNT(*) AS TransactionCount,
    ROUND(SUM(t.amount_usd), 2) AS TransactionValue_USD
FROM transactions t
JOIN countries c
    ON t.location_country_code = c.country_code
GROUP BY c.country_name, t.location_country_code
ORDER BY TransactionCount DESC;

/*
Business Takeaway:
This identifies the highest-activity transaction countries and provides the
volume baseline needed before comparing country fraud rates.
*/


/* -----------------------------------------------------------------------------
6. How does transaction activity vary by month?
----------------------------------------------------------------------------- */

SELECT
    DATE_FORMAT(transaction_date, '%Y-%m') AS TransactionMonth,
    COUNT(*) AS TransactionCount,
    ROUND(SUM(amount_usd), 2) AS TransactionValue_USD
FROM transactions
GROUP BY DATE_FORMAT(transaction_date, '%Y-%m')
ORDER BY TransactionMonth;

/*
Business Takeaway:
Monthly activity provides the operating baseline for identifying seasonal or
time-based changes in fraud exposure.
*/


/* -----------------------------------------------------------------------------
7. Which devices or channels are used most frequently?
----------------------------------------------------------------------------- */

SELECT
    d.device_type AS DeviceType,
    COUNT(*) AS TransactionCount,
    ROUND(
        100.0 * COUNT(*) / (SELECT COUNT(*) FROM transactions),
        2
    ) AS UsageShare_pct
FROM transactions t
JOIN devices d
    ON t.device_id = d.device_id
GROUP BY d.device_type
ORDER BY TransactionCount DESC;

/*
Business Takeaway:
Device usage is concentrated across a small number of device types, so fraud
rates should be compared with device volume rather than counts alone.
*/


/* -----------------------------------------------------------------------------
8. How many unique customers and merchants are active?
----------------------------------------------------------------------------- */

SELECT
    COUNT(DISTINCT customer_id) AS ActiveCustomers,
    COUNT(DISTINCT merchant_id) AS ActiveMerchants
FROM transactions;

/*
Business Takeaway:
This establishes the active customer and merchant population represented in
the transaction history.
*/


/* =============================================================================
C. STAGE 2 — FRAUD SITUATION
============================================================================= */


/* -----------------------------------------------------------------------------
1. What percentage of transactions are marked as fraudulent?
----------------------------------------------------------------------------- */

SELECT
    COUNT(*) AS TotalTransactions,
    SUM(is_fraud = 'Yes') AS FraudulentTransactions,
    ROUND(
        100.0 * SUM(is_fraud = 'Yes') / COUNT(*),
        2
    ) AS FraudRate_pct
FROM transactions;

/*
Business Takeaway:
Approximately 17.14% of transactions are labelled fraudulent in the supplied
dataset, creating a material fraud-monitoring population.
*/


/* -----------------------------------------------------------------------------
2. What is the total value of fraudulent transactions?
----------------------------------------------------------------------------- */

SELECT
    SUM(is_fraud = 'Yes') AS FraudulentTransactions,
    ROUND(
        SUM(CASE WHEN is_fraud = 'Yes' THEN amount_usd ELSE 0 END),
        2
    ) AS FraudulentTransactionValue_USD
FROM transactions;

/*
Business Takeaway:
Fraud-labelled transactions represent approximately $10.08M in transaction
value.
*/


/* -----------------------------------------------------------------------------
3. Average fraudulent amount vs legitimate amount
----------------------------------------------------------------------------- */

SELECT
    CASE
        WHEN is_fraud = 'Yes' THEN 'Fraudulent'
        ELSE 'Legitimate'
    END AS TransactionClass,
    COUNT(*) AS TransactionCount,
    ROUND(AVG(amount_usd), 2) AS AverageAmount_USD
FROM transactions
GROUP BY is_fraud;

/*
Business Takeaway:
Comparing the two averages shows whether fraud-labelled activity is associated
with larger transaction amounts.
*/


/* -----------------------------------------------------------------------------
4. Which months experienced the highest number of fraudulent transactions?
----------------------------------------------------------------------------- */

SELECT
    DATE_FORMAT(transaction_date, '%Y-%m') AS TransactionMonth,
    SUM(is_fraud = 'Yes') AS FraudulentTransactions,
    COUNT(*) AS TotalTransactions,
    ROUND(
        100.0 * SUM(is_fraud = 'Yes') / COUNT(*),
        2
    ) AS FraudRate_pct
FROM transactions
GROUP BY DATE_FORMAT(transaction_date, '%Y-%m')
ORDER BY FraudulentTransactions DESC;

/*
Business Takeaway:
November 2025 records the highest number of fraudulent transactions (324).
The monthly fraud rate should be considered alongside volume when assessing
whether a month represents a genuine deterioration.
*/


/* -----------------------------------------------------------------------------
5. Which transaction types have the highest fraud rate?
----------------------------------------------------------------------------- */

SELECT
    tt.type_name AS TransactionType,
    COUNT(*) AS TotalTransactions,
    SUM(t.is_fraud = 'Yes') AS FraudulentTransactions,
    ROUND(
        100.0 * SUM(t.is_fraud = 'Yes') / COUNT(*),
        2
    ) AS FraudRate_pct
FROM transactions t
JOIN transaction_types tt
    ON t.type_id = tt.type_id
GROUP BY tt.type_name
ORDER BY FraudRate_pct DESC;

/*
Business Takeaway:
Online Payment has the highest fraud rate (20.75%), then Bill Pay (19.74%); 
Transfers are lowest (13.02%). Purchases contribute the most fraud value ($4.06M) because of their volume.

*/


/* -----------------------------------------------------------------------------
6. Which merchant categories have the highest fraud rate?
----------------------------------------------------------------------------- */

SELECT
    mc.category_name AS MerchantCategory,
    COUNT(*) AS TotalTransactions,
    SUM(t.is_fraud = 'Yes') AS FraudulentTransactions,
    ROUND(
        100.0 * SUM(t.is_fraud = 'Yes') / COUNT(*),
        2
    ) AS FraudRate_pct
FROM transactions t
JOIN merchants m
    ON t.merchant_id = m.merchant_id
JOIN merchant_categories mc
    ON m.category_id = mc.category_id
GROUP BY mc.category_name
ORDER BY FraudRate_pct DESC;

/*
Business Takeaway:
Cash Advance has the highest category fraud rate at approximately 22.95%.
Food & Dining has the lowest at approximately 11.73%.
*/


/* -----------------------------------------------------------------------------
7. Which countries have the highest fraud rate?
----------------------------------------------------------------------------- */

SELECT
    c.country_name,
    t.location_country_code,
    COUNT(*) AS TotalTransactions,
    SUM(t.is_fraud = 'Yes') AS FraudulentTransactions,
    ROUND(
        100.0 * SUM(t.is_fraud = 'Yes') / COUNT(*),
        2
    ) AS FraudRate_pct
FROM transactions t
JOIN countries c
    ON t.location_country_code = c.country_code
GROUP BY c.country_name, t.location_country_code
ORDER BY FraudRate_pct DESC;

/*
Business Takeaway:
IND has the highest country-level fraud rate at approximately 31.91%, followed
by BRA and CHN at approximately 25.78% and 25.74%.
*/


/* -----------------------------------------------------------------------------
8. Which devices are associated with the highest fraud rate?
----------------------------------------------------------------------------- */

SELECT
    d.device_type AS DeviceType,
    COUNT(*) AS TotalTransactions,
    SUM(t.is_fraud = 'Yes') AS FraudulentTransactions,
    ROUND(
        100.0 * SUM(t.is_fraud = 'Yes') / COUNT(*),
        2
    ) AS FraudRate_pct
FROM transactions t
JOIN devices d
    ON t.device_id = d.device_id
GROUP BY d.device_type
ORDER BY FraudRate_pct DESC;

/*
Business Takeaway:
POS Terminal shows the highest fraud rate (19.69%) and ATM the lowest (14.32%). 
Device differences exist but are modest compared with country or behavioural signals.
*/


/* -----------------------------------------------------------------------------
9. Is fraud increasing or decreasing over time?
----------------------------------------------------------------------------- */

WITH MonthlyFraud AS
(
    SELECT
        DATE_FORMAT(transaction_date, '%Y-%m') AS TransactionMonth,
        COUNT(*) AS TotalTransactions,
        SUM(is_fraud = 'Yes') AS FraudulentTransactions
    FROM transactions
    GROUP BY DATE_FORMAT(transaction_date, '%Y-%m')
)
SELECT
    TransactionMonth,
    TotalTransactions,
    FraudulentTransactions,
    ROUND(
        100.0 * FraudulentTransactions / TotalTransactions,
        2
    ) AS FraudRate_pct,
    FraudulentTransactions
        - LAG(FraudulentTransactions) OVER
          (ORDER BY TransactionMonth) AS MoM_FraudCountChange
FROM MonthlyFraud
ORDER BY TransactionMonth;

/*
Business Takeaway:
Quarterly fraud rates are stable between 16.6% and 18.0%, but 2025-Q4 is the highest quarter (930 fraud txns, 17.99%, +1.00 pp vs Q3). 
Fraud is broadly flat with a mild upward drift at the end of the period.

*/


/* =============================================================================
D. STAGE 3 — SUSPICIOUS TRANSACTION PATTERNS
============================================================================= */


/* -----------------------------------------------------------------------------
1. Which transactions are significantly higher than the customer's recent
    average transaction amount?

ASSUMPTION:
"Significantly higher" = transaction amount > 1.5 × customer's supplied
7-day average transaction amount.
----------------------------------------------------------------------------- */

SELECT
    transaction_id,
    customer_id,
    transaction_date,
    amount_usd,
    avg_transaction_amount_7days,
    ROUND(
        amount_usd / NULLIF(avg_transaction_amount_7days, 0),
        2
    ) AS AmountToRecentAverage_Ratio,
    is_fraud
FROM transactions
WHERE avg_transaction_amount_7days > 0
  AND amount_usd > 1.5 * avg_transaction_amount_7days
ORDER BY AmountToRecentAverage_Ratio DESC;

/*
Business Takeaway:
Transactions above 1.5× the recent average show a higher fraud rate of about
27.93%, compared with about 15.85% for the remaining transactions.
*/


/* -----------------------------------------------------------------------------
2. Which transactions occurred when previous-transaction activity was
    unusually high?

ASSUMPTION:
The supplied field is highly right-skewed, with a maximum of 6. Use >= 3
previous transactions in 24 hours as a transparent high-velocity screen.
----------------------------------------------------------------------------- */

SELECT
    t.transaction_id,
    t.customer_id,
    t.transaction_date,
    t.transaction_time,
    t.amount_usd,
    t.num_previous_transactions_24hr,
    t.is_fraud
FROM transactions AS t
WHERE t.num_previous_transactions_24hr >= 3
ORDER BY
    t.num_previous_transactions_24hr DESC,
    t.transaction_date,
    t.transaction_time;

/*
Business Takeaway:
The 3+ previous-transactions screen identifies a small set of high-velocity
events. It should be used as a review indicator rather than proof of fraud.
*/


/* -----------------------------------------------------------------------------
3. How does fraud rate change when transaction country and IP country differ?
----------------------------------------------------------------------------- */

SELECT
    CASE
        WHEN location_country_code = ip_country_code
            THEN 'Country Match'
        ELSE 'Country/IP Mismatch'
    END AS GeographicPattern,
    COUNT(*) AS TotalTransactions,
    SUM(is_fraud = 'Yes') AS FraudulentTransactions,
    ROUND(
        100.0 * SUM(is_fraud = 'Yes') / COUNT(*),
        2
    ) AS FraudRate_pct
FROM transactions
GROUP BY
    CASE
        WHEN location_country_code = ip_country_code
            THEN 'Country Match'
        ELSE 'Country/IP Mismatch'
    END;

/*
Business Takeaway:
Country/IP mismatch transactions have a much higher fraud rate (about 58.11%)
than matched transactions (about 15.82%), making mismatch a strong monitoring
indicator in this dataset.
*/


/* -----------------------------------------------------------------------------
4. Which device types show higher fraud rates?
----------------------------------------------------------------------------- */

SELECT
    d.device_type,
    COUNT(*) AS TotalTransactions,
    ROUND(
        100.0 * SUM(t.is_fraud = 'Yes') / COUNT(*),
        2
    ) AS FraudRate_pct
FROM transactions t
JOIN devices d ON t.device_id = d.device_id
GROUP BY d.device_type
ORDER BY FraudRate_pct DESC;

/*
Business Takeaway:
POS Terminal (lift 1.15) and Tablet (1.05) are above average; ATM (0.84) and Desktop (0.91) are below. 
On every device, a geo mismatch pushes fraud above 54%, so geography matters far more than device type.

*/


/* -----------------------------------------------------------------------------
5. Which merchant categories have unusually high fraud rates?

ASSUMPTION:
"Unusually high" = category fraud rate above the overall transaction fraud rate.
----------------------------------------------------------------------------- */

WITH OverallRate AS
(
    SELECT
        100.0 * SUM(is_fraud = 'Yes') / COUNT(*) AS OverallFraudRate
    FROM transactions
),
CategoryRate AS
(
    SELECT
        mc.category_name AS MerchantCategory,
        COUNT(*) AS TotalTransactions,
        SUM(t.is_fraud = 'Yes') AS FraudulentTransactions,
        100.0 * SUM(t.is_fraud = 'Yes') / COUNT(*) AS FraudRate
    FROM transactions t
    JOIN merchants m ON t.merchant_id = m.merchant_id
    JOIN merchant_categories mc ON m.category_id = mc.category_id
    GROUP BY mc.category_name
)
SELECT
    cr.MerchantCategory,
    cr.TotalTransactions,
    cr.FraudulentTransactions,
    ROUND(cr.FraudRate, 2) AS FraudRate_pct,
    ROUND(o.OverallFraudRate, 2) AS OverallFraudRate_pct
FROM CategoryRate cr
CROSS JOIN OverallRate o
WHERE cr.FraudRate > o.OverallFraudRate
ORDER BY cr.FraudRate DESC;

/*
Business Takeaway:
Cash Advance, Travel and Retail are above the overall fraud-rate benchmark and
should receive comparatively stronger category-level monitoring.
*/


/* -----------------------------------------------------------------------------
6. Are fraudulent transactions more common during certain hours?
----------------------------------------------------------------------------- */

SELECT
    HOUR(transaction_time) AS TransactionHour,
    COUNT(*) AS TotalTransactions,
    SUM(is_fraud = 'Yes') AS FraudulentTransactions,
    ROUND(
        100.0 * SUM(is_fraud = 'Yes') / COUNT(*),
        2
    ) AS FraudRate_pct
FROM transactions
GROUP BY HOUR(transaction_time)
ORDER BY FraudRate_pct DESC;

/*
Business Takeaway:
02:00 has the highest hourly fraud rate at approximately 22.52%; late-night
hours show somewhat elevated risk but should not be treated as causation.
*/


/* -----------------------------------------------------------------------------
7. Which transaction types are most associated with high-value fraud?

ASSUMPTION:
"High-value fraud" = fraudulent transaction above the overall fraudulent
transaction average.
----------------------------------------------------------------------------- */

WITH FraudAverage AS
(
    SELECT AVG(amount_usd) AS AvgFraudAmount
    FROM transactions
    WHERE is_fraud = 'Yes'
)
SELECT
    tt.type_name AS TransactionType,
    COUNT(*) AS HighValueFraudTransactions,
    ROUND(SUM(t.amount_usd), 2) AS HighValueFraudAmount_USD,
    ROUND(AVG(t.amount_usd), 2) AS AverageFraudAmount_USD
FROM transactions t
JOIN transaction_types tt ON t.type_id = tt.type_id
CROSS JOIN FraudAverage fa
WHERE t.is_fraud = 'Yes'
  AND t.amount_usd > fa.AvgFraudAmount
GROUP BY tt.type_name
ORDER BY HighValueFraudAmount_USD DESC;

/*
Business Takeaway:
Purchases contribute the most high-value fraud ($1.89M) while Online Payment has the highest high-value fraud rate (35.02%). 
High-value Online Payments and Bill Payments deserve tighter thresholds.

*/


/* -----------------------------------------------------------------------------
8. Are there customers whose transaction activity is unusually high?

ASSUMPTION:
"Unusually high" = customer transaction count above the 95th percentile.
----------------------------------------------------------------------------- */

WITH CustomerActivity AS
(
    SELECT
        customer_id,
        COUNT(*) AS TransactionCount
    FROM transactions
    GROUP BY customer_id
),
CustomerThreshold AS
(
    SELECT
        TransactionCount,
        CUME_DIST() OVER (ORDER BY TransactionCount) AS CumeDist
    FROM CustomerActivity
)
SELECT
    ca.customer_id,
    ca.TransactionCount
FROM CustomerActivity ca
WHERE ca.TransactionCount >
(
    SELECT MAX(TransactionCount)
    FROM CustomerThreshold
    WHERE CumeDist <= 0.95
)
ORDER BY ca.TransactionCount DESC;

/*
Business Takeaway:
The query isolates the highest-activity customer tail without imposing an
arbitrary fixed transaction count.
*/


/* -----------------------------------------------------------------------------
9. Which merchants have a high number of fraudulent transactions?

ASSUMPTION:
Return the top 20 merchants by fraud count.
----------------------------------------------------------------------------- */

SELECT
    m.merchant_id,
    m.merchant_name,
    COUNT(*) AS TotalTransactions,
    SUM(t.is_fraud = 'Yes') AS FraudulentTransactions,
    ROUND(
        100.0 * SUM(t.is_fraud = 'Yes') / COUNT(*),
        2
    ) AS FraudRate_pct
FROM transactions t
JOIN merchants m ON t.merchant_id = m.merchant_id
GROUP BY m.merchant_id, m.merchant_name
ORDER BY FraudulentTransactions DESC
LIMIT 20;

/*
Business Takeaway:
Fraud counts are concentrated among a subset of merchants; the highest-count
merchants should be reviewed using fraud rate and transaction volume together.
*/


/* -----------------------------------------------------------------------------
10. Are fraudulent transactions concentrated among a small number of customers
    or merchants?
----------------------------------------------------------------------------- */

WITH CustomerFraud AS
(
    SELECT
        customer_id,
        SUM(is_fraud = 'Yes') AS FraudCount
    FROM transactions
    GROUP BY customer_id
),
MerchantFraud AS
(
    SELECT
        merchant_id,
        SUM(is_fraud = 'Yes') AS FraudCount
    FROM transactions
    GROUP BY merchant_id
),
CustomerRanked AS
(
    SELECT
        *,
        ROW_NUMBER() OVER (ORDER BY FraudCount DESC) AS rn
    FROM CustomerFraud
),
MerchantRanked AS
(
    SELECT
        *,
        ROW_NUMBER() OVER (ORDER BY FraudCount DESC) AS rn
    FROM MerchantFraud
)
SELECT
    'Customers' AS EntityType,
    SUM(FraudCount) AS FraudTransactionsInTop10,
    ROUND(
        100.0 * SUM(FraudCount) /
        (SELECT SUM(FraudCount) FROM CustomerFraud),
        2
    ) AS ShareOfAllFraud_pct
FROM CustomerRanked
WHERE rn <= 10
UNION ALL
SELECT
    'Merchants',
    SUM(FraudCount),
    ROUND(
        100.0 * SUM(FraudCount) /
        (SELECT SUM(FraudCount) FROM MerchantFraud),
        2
    )
FROM MerchantRanked
WHERE rn <= 10;

/*
Business Takeaway:
The top 10 customers account for about 3.79% of fraud-labelled transactions,
while the top 10 merchants account for about 6.44%; merchant concentration is
therefore stronger than customer concentration in this dataset.
*/


/* =============================================================================
E. STAGE 4 — CUSTOMER BEHAVIOUR
Questions 44–53
============================================================================= */


/* -----------------------------------------------------------------------------
1. Which customers have the highest number of transactions?
----------------------------------------------------------------------------- */

SELECT
    c.customer_id,
    c.customer_name,
    c.customer_segment,
    COUNT(t.transaction_id) AS TransactionCount
FROM customers c
JOIN transactions t ON c.customer_id = t.customer_id
GROUP BY
    c.customer_id,
    c.customer_name,
    c.customer_segment
ORDER BY TransactionCount DESC
LIMIT 20;

/*
Business Takeaway:
The most active customers each made 89-91 transactions (about 4.5x the average of 20) and are mostly Retail. 
Their fraud counts vary widely (6 to 25), so volume and fraud must be read together.

*/


/* -----------------------------------------------------------------------------
2. Which customers have the highest total transaction value?
----------------------------------------------------------------------------- */

SELECT
    c.customer_id,
    c.customer_name,
    ROUND(SUM(t.amount_usd), 2) AS TotalTransactionValue_USD,
    COUNT(*) AS TransactionCount
FROM customers c
JOIN transactions t ON c.customer_id = t.customer_id
GROUP BY c.customer_id, c.customer_name
ORDER BY TotalTransactionValue_USD DESC
LIMIT 20;

/*
Business Takeaway:
High-value customers can create greater financial exposure and should be
reviewed together with fraud count and fraud rate.
*/


/* -----------------------------------------------------------------------------
3. Which customers have the highest number of fraudulent transactions?
----------------------------------------------------------------------------- */

SELECT
    c.customer_id,
    c.customer_name,
    COUNT(*) AS TotalTransactions,
    SUM(t.is_fraud = 'Yes') AS FraudulentTransactions
FROM customers c
JOIN transactions t ON c.customer_id = t.customer_id
GROUP BY c.customer_id, c.customer_name
HAVING FraudulentTransactions > 0
ORDER BY FraudulentTransactions DESC
LIMIT 20;

/*
Business Takeaway:
This identifies customers with the largest absolute fraud history, which is
useful for prioritising review when combined with transaction volume.
*/


/* -----------------------------------------------------------------------------
4. Which customers have the highest fraud rate?
----------------------------------------------------------------------------- */

SELECT
    c.customer_id,
    c.customer_name,
    COUNT(*) AS TotalTransactions,
    SUM(t.is_fraud = 'Yes') AS FraudulentTransactions,
    ROUND(
        100.0 * SUM(t.is_fraud = 'Yes') / COUNT(*),
        2
    ) AS FraudRate_pct
FROM customers c
JOIN transactions t ON c.customer_id = t.customer_id
GROUP BY c.customer_id, c.customer_name
HAVING COUNT(*) >= 10
ORDER BY FraudRate_pct DESC
LIMIT 20;

/*
Business Takeaway:
A minimum 10-transaction volume is used to avoid unstable rates from customers
with only one or two transactions.
*/


/* -----------------------------------------------------------------------------
5. Which customers have transaction amounts significantly above their
    recent average?
----------------------------------------------------------------------------- */

SELECT
    customer_id,
    COUNT(*) AS TransactionsAbove1_5xAverage,
    ROUND(MAX(amount_usd / NULLIF(avg_transaction_amount_7days,0)), 2)
        AS HighestAmountRatio,
    SUM(is_fraud = 'Yes') AS FraudulentTransactions
FROM transactions
WHERE avg_transaction_amount_7days > 0
  AND amount_usd > 1.5 * avg_transaction_amount_7days
GROUP BY customer_id
ORDER BY TransactionsAbove1_5xAverage DESC, HighestAmountRatio DESC
LIMIT 20;

/*
Business Takeaway:
Repeated large deviations from recent customer spending patterns are useful
behavioural indicators and should be combined with fraud history.
*/


/* -----------------------------------------------------------------------------
6. Which customers show unusually high transaction activity within 24 hours?

ASSUMPTION:
A transaction is considered high velocity when it has >=3 previous
transactions in the preceding 24-hour window.
----------------------------------------------------------------------------- */

SELECT
    customer_id,
    COUNT(*) AS HighVelocityTransactions,
    MAX(num_previous_transactions_24hr) AS MaximumPreviousTransactions_24hr,
    SUM(is_fraud = 'Yes') AS FraudulentTransactions
FROM transactions
WHERE num_previous_transactions_24hr >= 3
GROUP BY customer_id
ORDER BY HighVelocityTransactions DESC, MaximumPreviousTransactions_24hr DESC;

/*
Business Takeaway:
The screen identifies customers with repeated high-velocity events. Because
the supplied field has a maximum of only 6, this indicator should remain part
of a combined risk assessment.
*/


/* -----------------------------------------------------------------------------
7. Which customers have transactions from multiple countries within a short
    period?

ASSUMPTION:
"Short period" = 24 hours. Both transaction dates and times are combined.
----------------------------------------------------------------------------- */

WITH CustomerCountryActivity AS
(
    SELECT
        customer_id,
        transaction_id,
        STR_TO_DATE(
            CONCAT(transaction_date, ' ', transaction_time),
            '%Y-%m-%d %H:%i:%s'
        ) AS TransactionTimestamp,
        location_country_code
    FROM transactions
),
CountryPairs AS
(
    SELECT DISTINCT
        a.customer_id
    FROM CustomerCountryActivity a
    JOIN CustomerCountryActivity b
        ON a.customer_id = b.customer_id
       AND a.location_country_code <> b.location_country_code
       AND ABS(
            TIMESTAMPDIFF(
                HOUR,
                a.TransactionTimestamp,
                b.TransactionTimestamp
            )
       ) <= 24
)
SELECT
    c.customer_id,
    c.customer_name
FROM customers c
JOIN CountryPairs p
    ON c.customer_id = p.customer_id
ORDER BY c.customer_id;

/*
Business Takeaway:
Multiple-country activity within 24 hours can indicate travel, account sharing,
or suspicious geographic behaviour; it requires contextual investigation.
*/


/* -----------------------------------------------------------------------------
8. Which customers have transactions from multiple devices?
----------------------------------------------------------------------------- */

SELECT
    c.customer_id,
    c.customer_name,
    COUNT(DISTINCT t.device_id) AS DistinctDevices,
    COUNT(*) AS TotalTransactions
FROM customers c
JOIN transactions t ON c.customer_id = t.customer_id
GROUP BY c.customer_id, c.customer_name
HAVING COUNT(DISTINCT t.device_id) > 1
ORDER BY DistinctDevices DESC, TotalTransactions DESC;

/*
Business Takeaway:
Multiple-device use is common enough to require context; customers using many
devices can be prioritised when this indicator overlaps with fraud history.
*/


/* -----------------------------------------------------------------------------
9. Which customers have both high transaction volume and high fraud exposure?

ASSUMPTION:
High volume = top 10% of customers by transaction count.
High fraud exposure = customer fraud rate above overall fraud rate.
----------------------------------------------------------------------------- */

WITH CustomerMetrics AS (
    SELECT
        customer_id,
        COUNT(*) AS TransactionCount,
        SUM(CASE WHEN is_fraud = 'Yes' THEN 1 ELSE 0 END) AS FraudCount,
        100.0 * SUM(CASE WHEN is_fraud = 'Yes' THEN 1 ELSE 0 END)
        / COUNT(*) AS FraudRate
    FROM transactions
    GROUP BY customer_id
),

CustomerVolumeRank AS (
    SELECT
        customer_id,
        TransactionCount,
        FraudCount,
        FraudRate,
        NTILE(10) OVER (
            ORDER BY TransactionCount DESC
        ) AS VolumeDecile
    FROM CustomerMetrics
),

OverallFraudRate AS (
    SELECT
        100.0 * SUM(
            CASE WHEN is_fraud = 'Yes' THEN 1 ELSE 0 END
        ) / COUNT(*) AS FraudRate
    FROM transactions
)

SELECT
    c.customer_id,
    c.customer_name,
    cv.TransactionCount,
    cv.FraudCount,
    ROUND(cv.FraudRate, 2) AS FraudRate_pct
FROM CustomerVolumeRank cv

JOIN customers c
    ON cv.customer_id = c.customer_id

CROSS JOIN OverallFraudRate ofr

WHERE cv.VolumeDecile = 1
  AND cv.FraudRate > ofr.FraudRate

ORDER BY
    cv.FraudCount DESC,
    cv.TransactionCount DESC;

/*
Business Takeaway:
The result isolates customers who combine unusually high activity with above-
average fraud exposure, making them stronger review candidates than volume
alone would indicate.
*/


/* -----------------------------------------------------------------------------
10. Which customers should be prioritised for further review based on multiple
    risk indicators?

RULE-BASED CUSTOMER RISK SCORE
Points:
+3 country/IP mismatch
+2 amount > 1.5 × recent average
+2 high velocity (>=3 previous transactions)
+2 high-risk merchant
+1 late-night transaction (00:00–05:59)

Classification:
0–2 Low
3–5 Medium
6+ High

This is an analytical exercise, not a production fraud model.
----------------------------------------------------------------------------- */

WITH TransactionRisk AS
(
    SELECT
        t.*,
        m.risk_level,
        (
            CASE WHEN t.location_country_code <> t.ip_country_code THEN 3 ELSE 0 END
            +
            CASE
                WHEN t.avg_transaction_amount_7days > 0
                 AND t.amount_usd > 1.5 * t.avg_transaction_amount_7days
                THEN 2 ELSE 0
            END
            +
            CASE WHEN t.num_previous_transactions_24hr >= 3 THEN 2 ELSE 0 END
            +
            CASE WHEN m.risk_level = 'High' THEN 2 ELSE 0 END
            +
            CASE
                WHEN HOUR(t.transaction_time) BETWEEN 0 AND 5
                THEN 1 ELSE 0
            END
        ) AS RiskPoints
    FROM transactions t
    JOIN merchants m ON t.merchant_id = m.merchant_id
),
CustomerRisk AS
(
    SELECT
        customer_id,
        COUNT(*) AS TotalTransactions,
        SUM(is_fraud = 'Yes') AS FraudulentTransactions,
        MAX(RiskPoints) AS MaxRiskPoints,
        AVG(RiskPoints) AS AvgRiskPoints,
        SUM(RiskPoints >= 6) AS HighRiskTransactions
    FROM TransactionRisk
    GROUP BY customer_id
)
SELECT
    c.customer_id,
    c.customer_name,
    cr.TotalTransactions,
    cr.FraudulentTransactions,
    ROUND(
        100.0 * cr.FraudulentTransactions / cr.TotalTransactions,
        2
    ) AS FraudRate_pct,
    cr.MaxRiskPoints,
    ROUND(cr.AvgRiskPoints, 2) AS AvgRiskPoints,
    cr.HighRiskTransactions,
    CASE
        WHEN cr.MaxRiskPoints >= 6 THEN 'High Risk'
        WHEN cr.MaxRiskPoints >= 3 THEN 'Medium Risk'
        ELSE 'Low Risk'
    END AS RiskClassification
FROM CustomerRisk cr
JOIN customers c ON cr.customer_id = c.customer_id
ORDER BY
    CASE
        WHEN cr.MaxRiskPoints >= 6 THEN 1
        WHEN cr.MaxRiskPoints >= 3 THEN 2
        ELSE 3
    END,
    cr.HighRiskTransactions DESC,
    cr.FraudulentTransactions DESC;

/*
Business Takeaway:
The score creates a transparent prioritisation layer by combining multiple
observable behaviours instead of treating any single indicator as proof of fraud.
*/


/* =============================================================================
F. STAGE 5 — MERCHANT & LOCATION RISK
============================================================================= */


/* -----------------------------------------------------------------------------
1. Which merchants have the highest number of fraudulent transactions?
----------------------------------------------------------------------------- */

SELECT
    m.merchant_id,
    m.merchant_name,
    COUNT(*) AS TotalTransactions,
    SUM(t.is_fraud = 'Yes') AS FraudulentTransactions
FROM transactions t
JOIN merchants m ON t.merchant_id = m.merchant_id
GROUP BY m.merchant_id, m.merchant_name
ORDER BY FraudulentTransactions DESC
LIMIT 20;

/*
Business Takeaway:
MER0001 and MER0007 each record 48 fraudulent transactions, making them
important candidates for enhanced review based on fraud count.
*/


/* -----------------------------------------------------------------------------
2. Which merchants have the highest fraud rate?

ASSUMPTION:
Require at least 30 transactions for a stable merchant-level comparison.
----------------------------------------------------------------------------- */

SELECT
    m.merchant_id,
    m.merchant_name,
    COUNT(*) AS TotalTransactions,
    SUM(t.is_fraud = 'Yes') AS FraudulentTransactions,
    ROUND(
        100.0 * SUM(t.is_fraud = 'Yes') / COUNT(*),
        2
    ) AS FraudRate_pct
FROM transactions t
JOIN merchants m ON t.merchant_id = m.merchant_id
GROUP BY m.merchant_id, m.merchant_name
HAVING COUNT(*) >= 30
ORDER BY FraudRate_pct DESC
LIMIT 20;

/*
Business Takeaway:
Merchant-level fraud rate should be interpreted with a minimum activity
threshold so that small samples do not dominate the ranking.
*/


/* -----------------------------------------------------------------------------
3. Which merchant categories generate the highest fraudulent transaction value?
----------------------------------------------------------------------------- */

SELECT
    mc.category_name AS MerchantCategory,
    COUNT(*) AS FraudulentTransactions,
    ROUND(
        SUM(CASE WHEN t.is_fraud = 'Yes' THEN t.amount_usd ELSE 0 END),
        2
    ) AS FraudulentTransactionValue_USD
FROM transactions t
JOIN merchants m ON t.merchant_id = m.merchant_id
JOIN merchant_categories mc ON m.category_id = mc.category_id
GROUP BY mc.category_name
ORDER BY FraudulentTransactionValue_USD DESC;

/*
Business Takeaway:
Cash Advance generates the largest fraudulent transaction value at approximately
$3.43M, followed by Travel at approximately $3.33M.
*/


/* -----------------------------------------------------------------------------
4. Which countries have the highest fraudulent transaction value?
----------------------------------------------------------------------------- */

SELECT
    c.country_name,
    t.location_country_code,
    COUNT(*) AS FraudulentTransactions,
    ROUND(
        SUM(CASE WHEN t.is_fraud = 'Yes' THEN t.amount_usd ELSE 0 END),
        2
    ) AS FraudulentTransactionValue_USD
FROM transactions t
JOIN countries c
    ON t.location_country_code = c.country_code
WHERE t.is_fraud = 'Yes'
GROUP BY c.country_name, t.location_country_code
ORDER BY FraudulentTransactionValue_USD DESC;

/*
Business Takeaway:
USA has the highest fraudulent transaction value at approximately $1.40M,
followed by AUS and CAN. High transaction volume contributes to this result,
so fraud rate should also be considered.
*/


/* -----------------------------------------------------------------------------
5. Which merchants have unusually high average transaction amounts?

ASSUMPTION:
"Unusually high" = merchant average above the overall transaction average.
----------------------------------------------------------------------------- */

WITH MerchantMetrics AS
(
    SELECT
        m.merchant_id,
        m.merchant_name,
        COUNT(*) AS TransactionCount,
        AVG(t.amount_usd) AS MerchantAverageAmount
    FROM transactions AS t
    JOIN merchants AS m
        ON t.merchant_id = m.merchant_id
    GROUP BY
        m.merchant_id,
        m.merchant_name
),
OverallAverage AS
(
    SELECT
        AVG(amount_usd) AS OverallAverageAmount
    FROM transactions
)
SELECT
    mm.merchant_id,
    mm.merchant_name,
    mm.TransactionCount,
    ROUND(mm.MerchantAverageAmount, 2) AS MerchantAverageAmount_USD
FROM MerchantMetrics AS mm
CROSS JOIN OverallAverage AS oa
WHERE mm.MerchantAverageAmount > oa.OverallAverageAmount
ORDER BY
    mm.MerchantAverageAmount DESC
LIMIT 20;

/*
Business Takeaway:
Merchants above the overall transaction average deserve monitoring when high
average amounts also coincide with elevated fraud rates.
*/


/* -----------------------------------------------------------------------------
6. Are certain merchant categories associated with location/IP mismatches?
----------------------------------------------------------------------------- */

SELECT
    mc.category_name AS MerchantCategory,
    COUNT(*) AS TotalTransactions,
    SUM(t.location_country_code <> t.ip_country_code) AS MismatchTransactions,
    ROUND(
        100.0 * SUM(t.location_country_code <> t.ip_country_code)
        / COUNT(*),
        2
    ) AS MismatchRate_pct,
    ROUND(
        100.0 *
        SUM(
            CASE
                WHEN t.location_country_code <> t.ip_country_code
                 AND t.is_fraud = 'Yes'
                THEN 1 ELSE 0
            END
        )
        / NULLIF(SUM(t.location_country_code <> t.ip_country_code), 0),
        2
    ) AS MismatchFraudRate_pct
FROM transactions t
JOIN merchants m ON t.merchant_id = m.merchant_id
JOIN merchant_categories mc ON m.category_id = mc.category_id
GROUP BY mc.category_name
ORDER BY MismatchRate_pct DESC;

/*
Business Takeaway:
This separates the frequency of geographic mismatches from the fraud rate
within mismatched transactions, avoiding a misleading single metric.
*/


/* -----------------------------------------------------------------------------
7. Which merchants should be prioritised for enhanced monitoring?

ASSUMPTION:
Candidate = at least 30 transactions AND fraud rate above overall fraud rate.
----------------------------------------------------------------------------- */

WITH OverallRate AS
(
    SELECT
        100.0 * SUM(is_fraud = 'Yes') / COUNT(*) AS FraudRate
    FROM transactions
),
MerchantMetrics AS
(
    SELECT
        m.merchant_id,
        m.merchant_name,
        COUNT(*) AS TransactionCount,
        SUM(t.is_fraud = 'Yes') AS FraudulentTransactions,
        100.0 * SUM(t.is_fraud = 'Yes') / COUNT(*) AS FraudRate,
        SUM(CASE WHEN t.location_country_code <> t.ip_country_code
                 THEN 1 ELSE 0 END) AS CountryIPMismatches
    FROM transactions t
    JOIN merchants m ON t.merchant_id = m.merchant_id
    GROUP BY m.merchant_id, m.merchant_name
)
SELECT
    mm.merchant_id,
    mm.merchant_name,
    mm.TransactionCount,
    mm.FraudulentTransactions,
    ROUND(mm.FraudRate, 2) AS FraudRate_pct,
    mm.CountryIPMismatches
FROM MerchantMetrics mm
CROSS JOIN OverallRate o
WHERE mm.TransactionCount >= 30
  AND mm.FraudRate > o.FraudRate
ORDER BY mm.FraudRate DESC, mm.FraudulentTransactions DESC;

/*
Business Takeaway:
This creates a practical enhanced-monitoring shortlist using both sufficient
merchant volume and above-average fraud exposure.
*/


/* -----------------------------------------------------------------------------
8. Are there merchants with high transaction volume but relatively low fraud rates?

ASSUMPTION:
High volume = top 20 merchants by transaction count.
Low fraud = below overall fraud rate.
----------------------------------------------------------------------------- */

WITH MerchantMetrics AS
(
    SELECT
        merchant_id,
        COUNT(*) AS TransactionCount,
        100.0 * SUM(is_fraud = 'Yes') / COUNT(*) AS FraudRate
    FROM transactions
    GROUP BY merchant_id
),
TopVolume AS
(
    SELECT *
    FROM MerchantMetrics
    ORDER BY TransactionCount DESC
    LIMIT 20
),
OverallRate AS
(
    SELECT
        100.0 * SUM(is_fraud = 'Yes') / COUNT(*) AS FraudRate
    FROM transactions
)
SELECT
    tv.merchant_id,
    m.merchant_name,
    tv.TransactionCount,
    ROUND(tv.FraudRate, 2) AS FraudRate_pct
FROM TopVolume tv
JOIN merchants m ON tv.merchant_id = m.merchant_id
CROSS JOIN OverallRate o
WHERE tv.FraudRate < o.FraudRate
ORDER BY tv.TransactionCount DESC;

/*
Business Takeaway:
These merchants demonstrate high activity without correspondingly high fraud
rates and can serve as operational benchmarks.
*/


/* -----------------------------------------------------------------------------
9. Which merchant categories have high fraud rates despite low transaction
    volume?

ASSUMPTION:
Low volume = below the median category transaction volume.
High fraud = above overall fraud rate.
----------------------------------------------------------------------------- */

WITH CategoryMetrics AS
(
    SELECT
        mc.category_name,
        COUNT(*) AS TransactionCount,
        100.0 * SUM(t.is_fraud = 'Yes') / COUNT(*) AS FraudRate
    FROM transactions t
    JOIN merchants m ON t.merchant_id = m.merchant_id
    JOIN merchant_categories mc ON m.category_id = mc.category_id
    GROUP BY mc.category_name
),
MedianVolume AS
(
    SELECT AVG(TransactionCount) AS MedianLikeVolume
    FROM
    (
        SELECT
            TransactionCount,
            ROW_NUMBER() OVER (ORDER BY TransactionCount) AS rn,
            COUNT(*) OVER () AS n
        FROM CategoryMetrics
    ) x
    WHERE rn IN (FLOOR((n+1)/2), CEIL((n+1)/2))
),
OverallRate AS
(
    SELECT
        100.0 * SUM(is_fraud = 'Yes') / COUNT(*) AS FraudRate
    FROM transactions
)
SELECT
    cm.category_name,
    cm.TransactionCount,
    ROUND(cm.FraudRate, 2) AS FraudRate_pct
FROM CategoryMetrics cm
CROSS JOIN MedianVolume mv
CROSS JOIN OverallRate o
WHERE cm.TransactionCount < mv.MedianLikeVolume
  AND cm.FraudRate > o.FraudRate
ORDER BY cm.FraudRate DESC;

/*
Business Takeaway:
A category can have a relatively small volume but still deserve monitoring
when its fraud rate is materially above the overall benchmark.
*/


/* =============================================================================
G. STAGE 6 — INVESTIGATION OPERATIONS
============================================================================= */


/* -----------------------------------------------------------------------------
1. How many investigation records are available, and how are they distributed
    by investigation status?
----------------------------------------------------------------------------- */

SELECT
    COUNT(*) AS TotalInvestigationRecords
FROM fraud_investigations;

SELECT
    investigation_status,
    COUNT(*) AS InvestigationCount,
    ROUND(
        100.0 * COUNT(*) / (SELECT COUNT(*) FROM fraud_investigations),
        2
    ) AS Share_pct
FROM fraud_investigations
GROUP BY investigation_status
ORDER BY InvestigationCount DESC;

/*
Business Takeaway:
There are 6,864 investigation records. Confirmed Fraud is the largest status
group, followed by False Positive and Under Review.
*/


/* -----------------------------------------------------------------------------
2. Which alert reasons appear most frequently?
----------------------------------------------------------------------------- */

SELECT
    alert_reason,
    COUNT(*) AS InvestigationCount
FROM fraud_investigations
GROUP BY alert_reason
ORDER BY InvestigationCount DESC;

/*
Business Takeaway:
The most frequent alert reasons are customer-average amount anomalies,
transaction velocity, high-risk merchant category, country/IP mismatch, and
customer-reported suspicious activity.
*/


/* -----------------------------------------------------------------------------
3. How many investigations are associated with each investigator?
----------------------------------------------------------------------------- */

SELECT
    investigator_name,
    COUNT(*) AS InvestigationCount
FROM fraud_investigations
GROUP BY investigator_name
ORDER BY InvestigationCount DESC;

/*
Business Takeaway:
Investigation workloads can be compared directly across investigators to
identify potential workload imbalance.
*/


/* -----------------------------------------------------------------------------
4. What is the average time between alert and resolution for resolved
    investigations?
----------------------------------------------------------------------------- */

SELECT
    ROUND(
        AVG(DATEDIFF(resolved_date, alert_date)),
        2
    ) AS AverageResolutionDays
FROM fraud_investigations
WHERE resolved_date IS NOT NULL
  AND investigation_status <> 'Under Review';

/*
Business Takeaway:
This measures operational resolution time only for investigations with a
resolution date; unresolved records are not included in the average.
*/


/* -----------------------------------------------------------------------------
5. Which investigation statuses have the highest total amount recovered?
----------------------------------------------------------------------------- */

SELECT
    investigation_status,
    ROUND(
        SUM(COALESCE(amount_recovered, 0)),
        2
    ) AS TotalAmountRecovered_USD,
    COUNT(*) AS InvestigationCount
FROM fraud_investigations
GROUP BY investigation_status
ORDER BY TotalAmountRecovered_USD DESC;

/*
Business Takeaway:
Recovered value should be interpreted together with status volume; a status
with many records can naturally accumulate more recovery.
*/


/* -----------------------------------------------------------------------------
6. What is the total amount recovered across investigation records?
----------------------------------------------------------------------------- */

SELECT
    ROUND(
        SUM(COALESCE(amount_recovered, 0)),
        2
    ) AS TotalAmountRecovered_USD
FROM fraud_investigations;

/*
Business Takeaway:
This provides the total recorded recovery represented by the investigation
records, not necessarily total institutional fraud recovery.
*/


/* -----------------------------------------------------------------------------
7. Which months have the highest investigation activity?
----------------------------------------------------------------------------- */

SELECT
    DATE_FORMAT(alert_date, '%Y-%m') AS AlertMonth,
    COUNT(*) AS InvestigationCount
FROM fraud_investigations
GROUP BY DATE_FORMAT(alert_date, '%Y-%m')
ORDER BY InvestigationCount DESC;

/*
Business Takeaway:
Monthly investigation volume highlights periods of increased operational
workload and can support investigation-capacity planning.
*/


/* -----------------------------------------------------------------------------
8. Which investigators handle the highest number of investigations?
----------------------------------------------------------------------------- */

SELECT
    investigator_name,
    COUNT(*) AS InvestigationCount,
    COUNT(DISTINCT investigation_status) AS StatusTypesHandled
FROM fraud_investigations
GROUP BY investigator_name
ORDER BY InvestigationCount DESC;

/*
Business Takeaway:
The ranking identifies investigators with the largest workloads; workload
should be monitored alongside resolution time and status mix.
*/


/* -----------------------------------------------------------------------------
9. How does amount recovered compare with transaction amount for investigated
    transactions?
----------------------------------------------------------------------------- */

SELECT
    fi.investigation_id,
    fi.transaction_id,
    ROUND(t.amount_usd, 2) AS TransactionAmount_USD,
    ROUND(COALESCE(fi.amount_recovered, 0), 2) AS AmountRecovered_USD,
    ROUND(
        100.0 * COALESCE(fi.amount_recovered, 0)
        / NULLIF(t.amount_usd, 0),
        2
    ) AS RecoveryRate_pct
FROM fraud_investigations fi
JOIN transactions t
    ON fi.transaction_id = t.transaction_id
ORDER BY RecoveryRate_pct DESC;

/*
Business Takeaway:
Recovery percentage should be interpreted per investigated transaction and
should not be treated as a complete loss-recovery KPI without knowing the
institution's investigation and recovery process.
*/


/* -----------------------------------------------------------------------------
10. What limitations should be considered when interpreting investigation
    status and recovery results?
----------------------------------------------------------------------------- */

SELECT
    'Under Review cases' AS metric,
    COUNT(*) AS value
FROM fraud_investigations
WHERE investigation_status = 'Under Review'

UNION ALL

SELECT
    'Under Review cases older than 90 days (at 2025-12-31)' AS metric,
    COUNT(*) AS value
FROM fraud_investigations
WHERE investigation_status = 'Under Review'
  AND DATEDIFF('2025-12-31', alert_date) > 90

UNION ALL

SELECT
    'Average age of open cases in days (at 2025-12-31)' AS metric,
    ROUND(
        AVG(DATEDIFF('2025-12-31', alert_date)),
        0
    ) AS value
FROM fraud_investigations
WHERE investigation_status = 'Under Review'

UNION ALL

SELECT
    'False Positive cases whose transaction is labelled is_fraud = Yes' AS metric,
    COUNT(*) AS value
FROM fraud_investigations fi
JOIN transactions t
    ON fi.transaction_id = t.transaction_id
WHERE fi.investigation_status = 'False Positive'
  AND t.is_fraud = 'Yes'

UNION ALL

SELECT
    'Non-fraud transactions that were investigated' AS metric,
    COUNT(*) AS value
FROM fraud_investigations fi
JOIN transactions t
    ON fi.transaction_id = t.transaction_id
WHERE t.is_fraud = 'No'

UNION ALL

SELECT
    'Average minutes from transaction to alert' AS metric,
    ROUND(
        AVG(
            TIMESTAMPDIFF(
                MINUTE,
                CONCAT(t.transaction_date, ' ', t.transaction_time),
                CONCAT(fi.alert_date, ' ', fi.alert_time)
            )
        ),
        0
    ) AS value
FROM fraud_investigations fi
JOIN transactions t
    ON fi.transaction_id = t.transaction_id;

/*
Business Takeaway:
Investigation records are operational records rather than a complete alert
population. Therefore, they should not be used alone to calculate precision,
recall, false-positive rates, or complete alert effectiveness.
*/


/* =============================================================================
H. SQL INSIGHT CHECKPOINT — COMBINED EVIDENCE
============================================================================= */


/* H1. Overall fraud exposure */
SELECT
    COUNT(*) AS TotalTransactions,
    SUM(is_fraud = 'Yes') AS FraudulentTransactions,
    ROUND(100.0 * SUM(is_fraud = 'Yes') / COUNT(*), 2) AS FraudRate_pct,
    ROUND(
        SUM(CASE WHEN is_fraud = 'Yes' THEN amount_usd ELSE 0 END),
        2
    ) AS FraudulentValue_USD
FROM transactions;


/* H2. Country/IP mismatch evidence */
SELECT
    CASE
        WHEN location_country_code = ip_country_code
        THEN 'Match'
        ELSE 'Mismatch'
    END AS GeographicPattern,
    COUNT(*) AS Transactions,
    ROUND(100.0 * SUM(is_fraud = 'Yes') / COUNT(*), 2) AS FraudRate_pct
FROM transactions
GROUP BY GeographicPattern;


/* H3. High-value behavioural indicator */
SELECT
    CASE
        WHEN avg_transaction_amount_7days > 0
         AND amount_usd > 1.5 * avg_transaction_amount_7days
        THEN 'Above 1.5x Recent Average'
        ELSE 'Within 1.5x Recent Average'
    END AS AmountPattern,
    COUNT(*) AS Transactions,
    ROUND(100.0 * SUM(is_fraud = 'Yes') / COUNT(*), 2) AS FraudRate_pct
FROM transactions
GROUP BY AmountPattern;


/* H4. High-risk category */
SELECT
    mc.category_name,
    COUNT(*) AS Transactions,
    ROUND(100.0 * SUM(t.is_fraud = 'Yes') / COUNT(*), 2) AS FraudRate_pct,
    ROUND(
        SUM(CASE WHEN t.is_fraud = 'Yes' THEN t.amount_usd ELSE 0 END),
        2
    ) AS FraudValue_USD
FROM transactions t
JOIN merchants m ON t.merchant_id = m.merchant_id
JOIN merchant_categories mc ON m.category_id = mc.category_id
GROUP BY mc.category_name
ORDER BY FraudRate_pct DESC;


/* =============================================================================
I. MANAGEMENT-LEVEL BUSINESS QUESTIONS
============================================================================= */


/* -----------------------------------------------------------------------------
1. What does the institution's overall transaction activity look like?
----------------------------------------------------------------------------- */

SELECT
    MIN(transaction_date) AS AnalysisStartDate,
    MAX(transaction_date) AS AnalysisEndDate,
    COUNT(*) AS TotalTransactions,
    COUNT(DISTINCT customer_id) AS ActiveCustomers,
    COUNT(DISTINCT merchant_id) AS ActiveMerchants,
    ROUND(SUM(amount_usd), 2) AS TotalTransactionValue_USD,
    ROUND(AVG(amount_usd), 2) AS AverageTransactionAmount_USD
FROM transactions;

/*
BUSINESS INTERPRETATION
- The institution processed 40,054 transactions worth approximately $44.33M
  during 01-Jan-2024 to 31-Dec-2025.
- Activity spans a broad customer and merchant population, so fraud monitoring
  must balance transaction volume with risk concentration.
*/


/* -----------------------------------------------------------------------------
2. What proportion of activity is fraudulent, and what is the associated value?
----------------------------------------------------------------------------- */

SELECT
    COUNT(*) AS TotalTransactions,
    SUM(is_fraud = 'Yes') AS FraudulentTransactions,
    ROUND(
        100.0 * SUM(is_fraud = 'Yes') / COUNT(*),
        2
    ) AS FraudRate_pct,
    ROUND(
        SUM(CASE WHEN is_fraud = 'Yes' THEN amount_usd ELSE 0 END),
        2
    ) AS FraudulentTransactionValue_USD,
    ROUND(
        100.0 *
        SUM(CASE WHEN is_fraud = 'Yes' THEN amount_usd ELSE 0 END)
        / SUM(amount_usd),
        2
    ) AS FraudValueShare_pct
FROM transactions;

/*
BUSINESS INTERPRETATION
- Fraud-labelled transactions represent about 17.14% of transaction count and
  approximately $10.08M of transaction value.
- The financial exposure is material enough to justify focused monitoring of
  the strongest behavioural and merchant-level indicators.
*/


/* -----------------------------------------------------------------------------
3. Which transaction types, categories, countries and devices show greatest
    fraud exposure?
----------------------------------------------------------------------------- */

SELECT
    'Transaction Type' AS Dimension,
    tt.type_name AS Category,
    COUNT(*) AS Transactions,
    ROUND(100.0 * SUM(t.is_fraud='Yes')/COUNT(*),2) AS FraudRate_pct,
    ROUND(SUM(CASE WHEN t.is_fraud='Yes' THEN t.amount_usd ELSE 0 END),2)
        AS FraudValue_USD
FROM transactions t
JOIN transaction_types tt ON t.type_id=tt.type_id
GROUP BY tt.type_name

UNION ALL

SELECT
    'Merchant Category',
    mc.category_name,
    COUNT(*),
    ROUND(100.0 * SUM(t.is_fraud='Yes')/COUNT(*),2),
    ROUND(SUM(CASE WHEN t.is_fraud='Yes' THEN t.amount_usd ELSE 0 END),2)
FROM transactions t
JOIN merchants m ON t.merchant_id=m.merchant_id
JOIN merchant_categories mc ON m.category_id=mc.category_id
GROUP BY mc.category_name

UNION ALL

SELECT
    'Country',
    t.location_country_code,
    COUNT(*),
    ROUND(100.0 * SUM(t.is_fraud='Yes')/COUNT(*),2),
    ROUND(SUM(CASE WHEN t.is_fraud='Yes' THEN t.amount_usd ELSE 0 END),2)
FROM transactions t
GROUP BY t.location_country_code

UNION ALL

SELECT
    'Device',
    d.device_type,
    COUNT(*),
    ROUND(100.0 * SUM(t.is_fraud='Yes')/COUNT(*),2),
    ROUND(SUM(CASE WHEN t.is_fraud='Yes' THEN t.amount_usd ELSE 0 END),2)
FROM transactions t
JOIN devices d ON t.device_id=d.device_id
GROUP BY d.device_type;

/*
BUSINESS INTERPRETATION
- Cash Advance has the highest category fraud rate (22.95%) and about $3.43M
  in fraudulent value.
- IND has the highest country fraud rate (31.91%), while USA has the highest
  fraudulent value (about $1.40M).
- DEV04 has the highest device fraud rate (19.69%), while TT04 has the highest
  transaction-type fraud rate (20.75%).
*/


/* -----------------------------------------------------------------------------
4. Which transaction characteristics appear most strongly associated with fraud?
----------------------------------------------------------------------------- */

WITH Indicators AS
(
    SELECT
        'Country/IP mismatch' AS Indicator,
        COUNT(*) AS Transactions,
        100.0 * SUM(is_fraud='Yes')/COUNT(*) AS FraudRate
    FROM transactions
    WHERE location_country_code <> ip_country_code

    UNION ALL

    SELECT
        'Amount > 1.5x recent average',
        COUNT(*),
        100.0 * SUM(is_fraud='Yes')/COUNT(*)
    FROM transactions
    WHERE avg_transaction_amount_7days > 0
      AND amount_usd > 1.5 * avg_transaction_amount_7days

    UNION ALL

    SELECT
        'Late night 00:00-05:59',
        COUNT(*),
        100.0 * SUM(is_fraud='Yes')/COUNT(*)
    FROM transactions
    WHERE HOUR(transaction_time) BETWEEN 0 AND 5

    UNION ALL

    SELECT
        'High velocity >=3 previous transactions',
        COUNT(*),
        100.0 * SUM(is_fraud='Yes')/COUNT(*)
    FROM transactions
    WHERE num_previous_transactions_24hr >= 3
)
SELECT
    Indicator,
    Transactions,
    ROUND(FraudRate,2) AS FraudRate_pct
FROM Indicators
ORDER BY FraudRate_pct DESC;

/*
BUSINESS INTERPRETATION
- Country/IP mismatch is the strongest observed indicator: about 58.11% of
  mismatched transactions are fraud-labelled.
- Amounts above 1.5× recent average also show elevated fraud exposure at about
  27.93%, while late-night activity is only moderately higher.
- These are associations in the synthetic dataset, not causal or production
  fraud-model conclusions.
*/


/* -----------------------------------------------------------------------------
5. Is fraud exposure concentrated among a small number of customers, merchants,
    or locations?
----------------------------------------------------------------------------- */

WITH CustomerFraud AS
(
    SELECT customer_id, SUM(is_fraud='Yes') AS FraudCount
    FROM transactions
    GROUP BY customer_id
),
MerchantFraud AS
(
    SELECT merchant_id, SUM(is_fraud='Yes') AS FraudCount
    FROM transactions
    GROUP BY merchant_id
),
CountryFraud AS
(
    SELECT location_country_code, SUM(is_fraud='Yes') AS FraudCount
    FROM transactions
    GROUP BY location_country_code
)
SELECT
    'Top 10 Customers' AS ConcentrationGroup,
    SUM(FraudCount) AS FraudCount,
    ROUND(100.0*SUM(FraudCount)/(SELECT SUM(FraudCount) FROM CustomerFraud),2)
        AS ShareOfFraud_pct
FROM
(
    SELECT FraudCount
    FROM CustomerFraud
    ORDER BY FraudCount DESC
    LIMIT 10
) x
UNION ALL
SELECT
    'Top 10 Merchants',
    SUM(FraudCount),
    ROUND(100.0*SUM(FraudCount)/(SELECT SUM(FraudCount) FROM MerchantFraud),2)
FROM
(
    SELECT FraudCount
    FROM MerchantFraud
    ORDER BY FraudCount DESC
    LIMIT 10
) x
UNION ALL
SELECT
    'Top 3 Countries',
    SUM(FraudCount),
    ROUND(100.0*SUM(FraudCount)/(SELECT SUM(FraudCount) FROM CountryFraud),2)
FROM
(
    SELECT FraudCount
    FROM CountryFraud
    ORDER BY FraudCount DESC
    LIMIT 3
) x;

/*
BUSINESS INTERPRETATION
- Fraud is more concentrated among top merchants than top customers: the top
  10 merchants account for about 6.44% of fraud-labelled transactions versus
  about 3.79% for the top 10 customers.
- Geographic concentration is also visible, but country volume and fraud rate
  must be evaluated together.
*/


/* -----------------------------------------------------------------------------
6. Which customers require additional review based on multiple indicators?
----------------------------------------------------------------------------- */

WITH CustomerMetrics AS
(
    SELECT
        customer_id,
        COUNT(*) AS Transactions,
        SUM(is_fraud='Yes') AS FraudCount,
        100.0*SUM(is_fraud='Yes')/COUNT(*) AS FraudRate,
        SUM(location_country_code<>ip_country_code) AS MismatchCount,
        SUM(
            CASE
                WHEN avg_transaction_amount_7days > 0
                 AND amount_usd > 1.5*avg_transaction_amount_7days
                THEN 1 ELSE 0
            END
        ) AS HighAmountCount,
        SUM(num_previous_transactions_24hr >= 3) AS HighVelocityCount,
        COUNT(DISTINCT device_id) AS DeviceCount
    FROM transactions
    GROUP BY customer_id
)
SELECT
    c.customer_id,
    c.customer_name,
    cm.Transactions,
    cm.FraudCount,
    ROUND(cm.FraudRate,2) AS FraudRate_pct,
    cm.MismatchCount,
    cm.HighAmountCount,
    cm.HighVelocityCount,
    cm.DeviceCount
FROM CustomerMetrics cm
JOIN customers c ON cm.customer_id=c.customer_id
WHERE cm.FraudCount > 0
  AND
  (
      cm.FraudRate > 17.14
      OR cm.MismatchCount > 0
      OR cm.HighAmountCount > 0
      OR cm.HighVelocityCount > 0
      OR cm.DeviceCount > 1
  )
ORDER BY
    cm.FraudCount DESC,
    cm.MismatchCount DESC,
    cm.HighAmountCount DESC
LIMIT 50;

/*
BUSINESS INTERPRETATION
- Customers should be prioritised when multiple indicators overlap rather than
  when a single transaction is unusual.
- The strongest candidates are those combining fraud history with mismatches,
  unusually large transactions, high velocity or multiple devices.
*/


/* -----------------------------------------------------------------------------
7. Which merchants or merchant categories should receive enhanced monitoring?
----------------------------------------------------------------------------- */

WITH MerchantMetrics AS
(
    SELECT
        m.merchant_id,
        m.merchant_name,
        mc.category_name,
        COUNT(*) AS Transactions,
        SUM(t.is_fraud='Yes') AS FraudCount,
        100.0*SUM(t.is_fraud='Yes')/COUNT(*) AS FraudRate,
        SUM(CASE WHEN t.is_fraud='Yes' THEN t.amount_usd ELSE 0 END)
            AS FraudValue
    FROM transactions t
    JOIN merchants m ON t.merchant_id=m.merchant_id
    JOIN merchant_categories mc ON m.category_id=mc.category_id
    GROUP BY m.merchant_id,m.merchant_name,mc.category_name
)
SELECT
    merchant_id,
    merchant_name,
    category_name,
    Transactions,
    FraudCount,
    ROUND(FraudRate,2) AS FraudRate_pct,
    ROUND(FraudValue,2) AS FraudValue_USD
FROM MerchantMetrics
WHERE Transactions >= 30
  AND FraudRate > 17.14
ORDER BY FraudRate DESC, FraudValue DESC
LIMIT 30;

/*
BUSINESS INTERPRETATION
- Cash Advance is the strongest category-level monitoring priority because it
  combines high volume, the highest category fraud rate and the highest fraud
  value.
- Individual merchants should be prioritised where both fraud rate and fraud
  value are elevated, rather than using fraud count alone.
*/


/* -----------------------------------------------------------------------------
8. What operational patterns can be observed in the investigation records?
----------------------------------------------------------------------------- */

SELECT
    investigation_status,
    COUNT(*) AS InvestigationCount,
    ROUND(SUM(COALESCE(amount_recovered,0)),2) AS Recovered_USD,
    ROUND(
        AVG(
            CASE
                WHEN resolved_date IS NOT NULL
                THEN DATEDIFF(resolved_date, alert_date)
            END
        ),
        2
    ) AS AvgResolutionDays
FROM fraud_investigations
GROUP BY investigation_status
ORDER BY InvestigationCount DESC;

/*
BUSINESS INTERPRETATION
- Confirmed Fraud is the dominant investigation status, followed by False
  Positive and Under Review.
- Investigation records can support workload, status and recovery analysis,
  but they do not represent a complete alert population.
*/


/* -----------------------------------------------------------------------------
9. What data-driven actions should the fraud operations team take next?
----------------------------------------------------------------------------- */

SELECT
    'Country/IP mismatch' AS PriorityArea,
    COUNT(*) AS EvidenceTransactions,
    ROUND(100.0*SUM(is_fraud='Yes')/COUNT(*),2) AS FraudRate_pct
FROM transactions
WHERE location_country_code<>ip_country_code

UNION ALL

SELECT
    'Cash Advance category',
    COUNT(*),
    ROUND(100.0*SUM(is_fraud='Yes')/COUNT(*),2)
FROM transactions t
JOIN merchants m ON t.merchant_id=m.merchant_id
JOIN merchant_categories mc ON m.category_id=mc.category_id
WHERE mc.category_name='Cash Advance'

UNION ALL

SELECT
    'Transactions >1.5x recent average',
    COUNT(*),
    ROUND(100.0*SUM(is_fraud='Yes')/COUNT(*),2)
FROM transactions
WHERE avg_transaction_amount_7days>0
  AND amount_usd>1.5*avg_transaction_amount_7days

UNION ALL

SELECT
    'DEV04',
    COUNT(*),
    ROUND(100.0*SUM(t.is_fraud='Yes')/COUNT(*),2)
FROM transactions t
WHERE device_id='DEV04';

/*
BUSINESS INTERPRETATION
1. Prioritise country/IP mismatch monitoring because it has the strongest
   observed fraud association.
2. Strengthen monitoring of Cash Advance and other above-benchmark categories.
3. Add behavioural checks for large deviations from recent customer averages.
4. Use device, customer and merchant indicators together for review queues.
*/


/* -----------------------------------------------------------------------------
10. What limitations should management consider?
----------------------------------------------------------------------------- */

SELECT
    'Synthetic dataset' AS Limitation,
    'Results are designed for SQL learning and should not be treated as production fraud performance.' AS Implication
UNION ALL
SELECT
    'Transaction fraud label',
    'is_fraud is the supplied analytical label; it does not establish why a transaction was classified as fraud.'
UNION ALL
SELECT
    'Investigation population',
    'Investigation records are not a complete alert population, so precision/recall cannot be inferred.'
UNION ALL
SELECT
    'Rule thresholds',
    'Thresholds such as 1.5x recent average and 3 previous transactions are analytical assumptions.'
UNION ALL
SELECT
    'Association vs causation',
    'A higher fraud rate associated with an indicator does not prove that the indicator causes fraud.'
UNION ALL
SELECT
    'Operational context',
    'Customer travel, device sharing and legitimate unusual spending may explain some flagged behaviour.';

/*
BUSINESS INTERPRETATION
- Management should treat these results as prioritisation evidence rather than
  automated decisions.
- Any production implementation would require broader alert data, confirmed
  investigation outcomes, model validation and operational controls.
*/
