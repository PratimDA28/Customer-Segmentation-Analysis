CREATE TABLE customers(
customer_id INT Primary Key,
signup_date DATE,
country VARCHAR(50)
)

CREATE TABLE transactions (
    transaction_id INT PRIMARY KEY,
    customer_id INT,
    transaction_date DATE,
    transaction_amount NUMERIC(10,2),
    transaction_status VARCHAR(20),
    FOREIGN KEY (customer_id) REFERENCES customers(customer_id)
);

SELECT * FROM customers;

SELECT * FROM transactions;

-- Initial Data Sanity Checks 
-- Row Counts

SELECT COUNT(*) FROM customers;
SELECT COUNT(*) FROM transactions;

-- Check Primary Key Uniqueness (for duplicates)

SELECT customer_id, count(*)
from customers 
group by 1 
having count(*)>1;

SELECT transaction_id, count(*)
from transactions 
group by 1 
having count(*)>1;

-- Null & Missing Value Checks

SELECT
    COUNT(*) FILTER (WHERE customer_id IS NULL) AS null_customer_id,
    COUNT(*) FILTER (WHERE signup_date IS NULL) AS null_signup_date
FROM customers;


SELECT
    COUNT(*) FILTER (WHERE customer_id IS NULL) AS null_customer_id,
    COUNT(*) FILTER (WHERE transaction_date IS NULL) AS null_transaction_date,
    COUNT(*) FILTER (WHERE transaction_amount IS NULL) AS null_amount
FROM transactions;

-- Referential Integrity Check (I confirmed every transaction belonged to a valid customer)

SELECT count(*)
from transactions t left join
customers c on t.customer_id = c.customer_id
where c.customer_id is null;

-- Transaction Status Filtering (Use only Completed transactions and Exclude Cancelled and Refunded)

SELECT transaction_status, count(*)
from transactions group by 1;

-- Create clean view for "Completed" Transactions (Only completed transactions were used to calculate customer value)

CREATE view clean_transactions as
SELECT * FROM 
transactions where transaction_status = 'Completed';

SELECT * FROM clean_transactions;

-- Value & Date Validation (Remove invalid monetary or future-dated records)
-- Invalid amounts & Future dates

SELECT count(*) from transactions
where transaction_amount <= 0;

SELECT count(*) from transactions
where transaction_date > Current_Date;

-- Time Scope Validation (Data aligns with agreed analysis window (e.g. last 12 months))

SELECT MIN(transaction_date), MAX(transaction_date)
FROM transactions;


-- “Before segmentation, I validated data integrity by 
-- checking duplicates, nulls, customer–transaction mapping, filtering only completed transactions, 
-- and removing invalid values.”

-- 2) Customer Metrics Creation (RFM Metrics) - How valuable is each customer based on their behavior?

/*
Metrics we will create:
Metric	Meaning
Recency	    How recently the customer purchased
Frequency	How often the customer purchased
Monetary	How much the customer spent

Interview line:

“I used Recency, Frequency, and Monetary metrics to capture customer value.”*/


-- 2.1) Define the Reference Date - We need one fixed date to calculate recency.

select max(transaction_date) from clean_transactions;

/* 2.2) 
Recency was calculated relative to the most recent transaction date
Create Customer-Level Metrics (SQL). RFM Query*/

create view customer_rfm as
select customer_id,
max(transaction_date) as last_purchase_date,
count(*) as frequency,
sum(transaction_amount) as monetary
from clean_transactions
group by customer_id;

select * from customer_rfm;

-- “I aggregated transaction data at customer level to compute frequency and monetary value.”

/* 2.3)  Calculate Recency (Days Since Last Purchase)*/

create view customer_rfm_final as 
select 
customer_id, frequency, monetary,
(select max(transaction_date) from clean_transactions)-last_purchase_date
as recency
FROM customer_rfm;

select * from customer_rfm_final;

-- 2.4)  Quick Sanity Checks. Check distributions

SELECT
    MIN(recency), MAX(recency),
    MIN(frequency), MAX(frequency),
    MIN(monetary), MAX(monetary)
FROM customer_rfm_final;

-- “I aggregated completed transactions at customer level and created RFM metrics
-- —recency, frequency, and monetary—to measure customer value.”


-- 3.1) Customer Segmentation (Logic & Grouping) (Convert RFM metrics into clear customer segments that the business can act on)
/*
Segments we will create:
High Value - High frequency, High monetary, Low recency (recent buyers)
Medium Value - Everyone else
Low Value - Low frequency, Low monetary, High recency (inactive)
*/

/*What problem this solves
You need answers to:

What counts as “buys more than most”?
What counts as “spends less than most”?
Answer: percentiles.

What percentiles mean (plain English)
33rd percentile → bottom one-third
66th percentile → top one-third

So:

bottom 33% → low
top 33% → high
middle → medium*/

SELECT 
PERCENTILE_CONT(0.33)WITHIN GROUP(ORDER BY frequency) as freq_low,
PERCENTILE_CONT(0.66)WITHIN GROUP(ORDER BY frequency) as freq_high,

PERCENTILE_CONT(0.33)WITHIN GROUP(ORDER BY monetary) as mon_low,
PERCENTILE_CONT(0.66)WITHIN GROUP(ORDER BY monetary) as mon_high,

PERCENTILE_CONT(0.33)WITHIN GROUP(ORDER BY recency) as rec_low,
PERCENTILE_CONT(0.66)WITHIN GROUP(ORDER BY recency) as rec_high
FROM customer_rfm_final;

/*
These values are percentile-based thresholds used to split customers into low, mid, and high RFM segments: 
the bottom 33% buy ≤6 times and spend ≤11.9k, the top 33% buy ≥9 times and spend ≥17.5k, 
while recency is reversed—customers who purchased within 18 days are the most recent, 
and those inactive for 51+ days are the least recent
*/

-- 3.2) ASSIGN CUSTOMER SEGMENTS

CREATE VIEW customer_segments AS
SELECT
    r.customer_id,
    r.recency,
    r.frequency,
    r.monetary,
    CASE
        WHEN r.frequency >= t.freq_high
         AND r.monetary >= t.mon_high
         AND r.recency <= t.rec_low
        THEN 'High Value'

        WHEN r.frequency <= t.freq_low
         AND r.monetary <= t.mon_low
         AND r.recency >= t.rec_high
        THEN 'Low Value'

        ELSE 'Medium Value'
    END AS customer_segment
FROM customer_rfm_final r
CROSS JOIN (
    SELECT
        PERCENTILE_CONT(0.33) WITHIN GROUP (ORDER BY frequency) AS freq_low,
        PERCENTILE_CONT(0.66) WITHIN GROUP (ORDER BY frequency) AS freq_high,
        PERCENTILE_CONT(0.33) WITHIN GROUP (ORDER BY monetary) AS mon_low,
        PERCENTILE_CONT(0.66) WITHIN GROUP (ORDER BY monetary) AS mon_high,
        PERCENTILE_CONT(0.33) WITHIN GROUP (ORDER BY recency) AS rec_low,
        PERCENTILE_CONT(0.66) WITHIN GROUP (ORDER BY recency) AS rec_high
    FROM customer_rfm_final
) t;

SELECT * FROM customer_segments;

-- 3.3) Segment distribution

SELECT customer_segment, COUNT(*)
FROM customer_segments
GROUP BY customer_segment;

-- 3.4) Revenue contribution
SELECT
    customer_segment,
    COUNT(*) AS customers,
    SUM(monetary) AS revenue
FROM customer_segments
GROUP BY customer_segment;


--What MUST be true
--High Value → fewer customers, highest revenue
--Low Value → many customers, lowest revenue
 
/*
RESULT :
The segmentation was validated by revenue contribution: 
High Value customers, though fewer, generated significantly higher revenue per customer, 
while Low Value customers contributed the least*/

-- 4.1) Validation & Business Sense Check

SELECT customer_segment,
count(customer_id) as customers,
sum(monetary) as total_revenue,
round(avg(monetary),2) as avg_revenue_per_customer
from customer_segments
group by 1;

/*High Value → highest avg revenue
Low Value → lowest avg revenue
If this fails → segmentation is wrong.
If it passes → logic is solid.*/

-- 4.2) Metric Separation Check

SELECT
    customer_segment,
    ROUND(AVG(recency), 1)   AS avg_recency,
    ROUND(AVG(frequency), 1) AS avg_frequency,
    ROUND(AVG(monetary), 2)  AS avg_monetary
FROM customer_segments
GROUP BY customer_segment;

-- 4.3) Edge Case Analysis

SELECT *
FROM customer_segments
WHERE customer_segment = 'Medium Value'
  AND monetary > 20000
ORDER BY recency DESC
LIMIT 10;

-- Some Medium Value customers have high historical spend but high recency. 
-- These are churn-risk customers and should be targeted with win-back campaigns.
-- If we ignore them, you lose serious revenue

/*Assumptions & Limitations
Assumptions we made:
Customer value is based only on completed transactions
All products are treated equally (no margin data)
Segmentation is behavior-based, not predictive

Why this is OK
Matches available data
Keeps logic explainable
Avoids over-claiming

“I clearly documented assumptions so stakeholders understood the scope and limitations of the analysis.”*/







