-- Zippto Night Owl v1.1 | M3 | MySQL 8
-- Requires the validated M1 and M2 views in zippto_v11.
-- Run this entire file in one tab. It only rebuilds temporary M3 tables.
-- No permanent tables or views are changed. No need to rerun M1 or M2.
USE zippto_v11;

-- Shared setup. Suppress only first-run notes for nonexistent temporary tables.
SET @m3_saved_notes = @@SESSION.sql_notes;
SET SESSION sql_notes = 0;
DROP TEMPORARY TABLE IF EXISTS m3_launch, m3_margin, m3_answers, m3_reference;
SET SESSION sql_notes = @m3_saved_notes;

-- Materialize the post-launch data once. These times are already in IST.
CREATE TEMPORARY TABLE m3_launch AS
SELECT order_id, customer_id, city, hour_band, gmv, net_gmv,
       refund_amount, promised_minutes, delivered_minutes
FROM clean_orders
WHERE placed_ist >= '2026-09-28 00:00:00'
  AND placed_ist <  '2026-11-23 00:00:00';

-- M2 allocates costs on nights with orders. Add each empty night once as a cost
-- with zero orders. Keep the literal cost-sheet formula and the refund scenario.
CREATE TEMPORARY TABLE m3_margin AS
SELECT city, hour_band, SUM(n) AS orders_n, SUM(cm) AS total_cm,
       SUM(adj) AS total_adjusted_cm
FROM (
    SELECT city, hour_band, COUNT(*) AS n, SUM(contribution) AS cm,
           SUM(adjusted_contribution) AS adj
    FROM m2_orders GROUP BY city, hour_band
    UNION ALL
    SELECT city, 'night', 0, -SUM(fixed_cost), -SUM(fixed_cost)
    FROM m2_store_nights WHERE night_orders = 0 GROUP BY city
) AS costs
GROUP BY city, hour_band;

CREATE TEMPORARY TABLE m3_answers (
    q TINYINT, seq_no TINYINT, metric VARCHAR(80),
    amount DECIMAL(20,6), places TINYINT, unit VARCHAR(12),
    PRIMARY KEY(q,seq_no)
);

-- Q1 | All 16 weeks, including the eight weeks before launch.
INSERT INTO m3_answers
SELECT 1,1,'Delivered orders',COUNT(*),0,'orders' FROM clean_orders;

-- Q2 | Rank cities by net GMV. Refunds were linked once in M1.
INSERT INTO m3_answers
SELECT 2, ROW_NUMBER() OVER (ORDER BY SUM(net_gmv) DESC,city),
       CONCAT('#',RANK() OVER (ORDER BY SUM(net_gmv) DESC),' ',city),
       SUM(net_gmv),2,'INR'
FROM m3_launch GROUP BY city;

-- Q3 | Each night order contributes 1 to the numerator.
INSERT INTO m3_answers
SELECT 3,1,'Night order share',
       ROUND(100.0 * SUM(hour_band='night') / NULLIF(COUNT(*),0),2),2,'%'
FROM m3_launch;

-- Q4 | AOV uses gross GMV, before refunds and discounts.
INSERT INTO m3_answers
SELECT 4,IF(hour_band='night',1,2),CONCAT(hour_band,' AOV'),
       ROUND(AVG(gmv),2),2,'INR/order'
FROM m3_launch GROUP BY hour_band;

-- Q5 | Exactly on the promised minute counts as on time.
INSERT INTO m3_answers
SELECT 5,IF(hour_band='night',1,2),CONCAT(hour_band,' on time'),
       ROUND(100.0 * SUM(delivered_minutes <= promised_minutes) / COUNT(*),2),2,'%'
FROM m3_launch GROUP BY hour_band;

-- Q6 | Divide total contribution by total orders, not by number of cities.
INSERT INTO m3_answers
SELECT 6,IF(hour_band='night',1,2),CONCAT(hour_band,' margin'),
       ROUND(SUM(total_cm)/NULLIF(SUM(orders_n),0),2),2,'INR/order'
FROM m3_margin GROUP BY hour_band;

-- Q7 | Lowest unrounded night contribution per order. Retain ties.
INSERT INTO m3_answers
WITH ranked AS (
  SELECT city, total_cm/orders_n AS cm_per_order,
         RANK() OVER (ORDER BY total_cm/orders_n) AS position_n
  FROM m3_margin WHERE hour_band='night' AND orders_n>0
)
SELECT 7,ROW_NUMBER() OVER (ORDER BY city),city,ROUND(cm_per_order,2),2,'INR/order'
FROM ranked WHERE position_n=1;

-- Q8 | Denominator is customers with at least one night purchase.
INSERT INTO m3_answers
SELECT 8,1,'Night repeat rate',ROUND(100.0*SUM(n>=2)/NULLIF(COUNT(*),0),2),2,'%'
FROM (
  SELECT customer_id, COUNT(*) AS n FROM m3_launch
  WHERE hour_band='night' GROUP BY customer_id
) AS night_buyers;

-- Q9 | Share of money refunded, not share of orders.
INSERT INTO m3_answers
SELECT 9,IF(hour_band='night',1,2),CONCAT(hour_band,' refund rate'),
       ROUND(100.0*SUM(refund_amount)/NULLIF(SUM(gmv),0),2),2,'%'
FROM m3_launch GROUP BY hour_band;

-- Q10 | M1 events are normalized and deduplicated, BEFORE tests or cancellations.
INSERT INTO m3_answers
SELECT 10,1,'Duplicate rows removed',
       (SELECT COUNT(*) FROM raw_orders)-(SELECT COUNT(*) FROM m1_events),0,'rows';

-- Q11 | Original UTC suffix, including duplicates, tests and refunds.
INSERT INTO m3_answers
SELECT 11,1,'UTC-stamped raw rows',COUNT(*),0,'rows'
FROM raw_orders WHERE RIGHT(created_at,1)='Z';

-- Q12 | Start with ALL assigned users. One grouped row per night buyer.
-- The LEFT JOIN keeps non-buyers. Cross-multiplication avoids rounding rates early.
INSERT INTO m3_answers
WITH buyers AS (
 SELECT customer_id,COUNT(*) AS n FROM m3_launch
 WHERE hour_band='night' GROUP BY customer_id
),
totals AS (
 SELECT SUM(a.experiment_group='free_delivery') AS free_users,
        SUM(a.experiment_group='control') AS control_users,
        SUM(IF(a.experiment_group='free_delivery',COALESCE(b.n,0),0)) AS free_n,
        SUM(IF(a.experiment_group='control',COALESCE(b.n,0),0)) AS control_n
 FROM raw_experiment_assignment a LEFT JOIN buyers b ON a.customer_id=b.customer_id
),
parts AS (
 SELECT 1 AS seq_no UNION ALL SELECT 2 UNION ALL SELECT 3
)
SELECT 12,seq_no,ELT(seq_no,'Free delivery','Control','Relative lift'),
       CASE seq_no
         WHEN 1 THEN ROUND(CAST(free_n AS DECIMAL(22,10))/NULLIF(free_users,0),6)
         WHEN 2 THEN ROUND(CAST(control_n AS DECIMAL(22,10))/NULLIF(control_users,0),6)
         WHEN 3 THEN ROUND(CAST(100*(free_n*control_users-control_n*free_users)
                        AS DECIMAL(28,10))/NULLIF(control_n*free_users,0),2)
       END, IF(seq_no=3,2,6), IF(seq_no=3,'%','orders/user')
FROM totals CROSS JOIN parts;

-- Result 1. The 12 answers come only from the queries above.
SELECT CONCAT('Q',q) AS question,
       GROUP_CONCAT(CONCAT(metric,' = ',FORMAT(amount,places,'en_US'),' ',unit)
                    ORDER BY seq_no SEPARATOR ' | ') AS answer
FROM m3_answers GROUP BY q ORDER BY q;

-- Result 2. Extra check on the refund assumption. Do not combine both margins.
SELECT hour_band, SUM(orders_n) AS orders_n,
       ROUND(SUM(total_cm)/SUM(orders_n),2) AS sheet_cm_per_order,
       ROUND(SUM(total_adjusted_cm)/SUM(orders_n),2) AS refund_adjusted_cm_per_order
FROM m3_margin GROUP BY hour_band ORDER BY hour_band;

-- Result 3. Independent v1.1 benchmarks for verification only, never answer inputs.
CREATE TEMPORARY TABLE m3_reference (
 q TINYINT, seq_no TINYINT, expected DECIMAL(20,6),
 PRIMARY KEY(q,seq_no)
);
INSERT INTO m3_reference VALUES
(1,1,316981),(2,1,32123771.74),(2,2,29164027.49),(2,3,17017372.66),(2,4,16815852.52),
(3,1,16.89),(4,1,475.08),(4,2,575.30),(5,1,80.31),(5,2,66.58),
(6,1,-21.52),(6,2,97.17),(7,1,-52.14),(8,1,85.72),(9,1,2.72),(9,2,1.81),
(10,1,3702),(11,1,102224),(12,1,0.746706),(12,2,0.650129),(12,3,14.85);

SELECT CONCAT('Q',r.q) AS question, COUNT(*) AS values_checked,
       IF(SUM(CASE WHEN a.amount=r.expected
                   AND (r.q<>7 OR a.metric='Hyderabad')
                   AND (r.q<>2 OR a.metric=ELT(r.seq_no,'#1 Bengaluru','#2 Mumbai','#3 Gurugram','#4 Hyderabad'))
                   THEN 1 ELSE 0 END)=COUNT(*),'PASS','CHECK') AS result
FROM m3_reference r LEFT JOIN m3_answers a ON a.q=r.q AND a.seq_no=r.seq_no
GROUP BY r.q ORDER BY r.q;
-- Expect 12 PASS rows and 21 answer values. This is a local cross-check, not an official key.
