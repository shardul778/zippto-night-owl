# Zippto Night Owl | 12 business answers

**Data** · India AI Open, Data Analyst Build, v1.1. All times are IST. Night runs from midnight up to 04:00, excluding 04:00. Day covers all other hours.

Q2–Q9 and Q12 cover 28 September through 22 November 2026. Q1 covers all 16 weeks. Q10–Q11 use the full import. Select a query to see its definition and SQL.

| ID | Measure | Answer | Query |
|---|---|---|---|
| Q1 | Cleaned deliveries · 16 weeks | 316,981 | [SQL](#q1) |
| Q2 | Net GMV by city, highest first | 1. Bengaluru ₹32,123,771.74<br>2. Mumbai ₹29,164,027.49<br>3. Gurugram ₹17,017,372.66<br>4. Hyderabad ₹16,815,852.52 | [SQL](#q2) |
| Q3 | Share of orders at night | 16.89% | [SQL](#q3) |
| Q4 | Average order value | Night ₹475.08 · Day ₹575.30 | [SQL](#q4) |
| Q5 | Delivered on time | Night 80.31% · Day 66.58% | [SQL](#q5) |
| Q6 | Contribution per order | Night −₹21.52 · Day +₹97.17 | [SQL](#q6) |
| Q7 | Lowest night contribution per order | Hyderabad, −₹52.14 | [SQL](#q7) |
| Q8 | Night buyers who ordered at least twice | 85.72% | [SQL](#q8) |
| Q9 | Refunded value as a share of GMV | Night 2.72% · Day 1.81% | [SQL](#q9) |
| Q10 | Duplicate rows removed | 3,702 | [SQL](#q10) |
| Q11 | Raw UTC rows | 102,224 | [SQL](#q11) |
| Q12 | Night orders per assigned user | Free delivery 0.746706 · Control 0.650129<br>Relative lift +14.85% | [SQL](#q12) |

## Margin assumption

Q6 and Q7 use the cost sheet formula. Net revenue equals 22% of (GMV − discount) plus delivery fee. Contribution deducts the hourly rider rate, ₹7 packaging and the allocated night store cost. Only the supplied costs are included.

The sheet does not explicitly say whether refunds reduce the goods base. Deducting 22% of refunds as a separate scenario gives **−₹24.36 at night** and **+₹94.88 by day**. Hyderabad remains lowest at −₹54.67. Both methods show a night loss.

## Shared setup

Run the setup once per MySQL 8 session after M1 and M2. Each query inserts its answer into a temporary table. Run each once, then use the [display query](#display). The companion script runs them in order and includes separate cross-checks against calculations from the same v1.1 data. These checks are independent of the competition's unpublished answer key.

```sql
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
```

## Q1

How many **delivered orders** are there after cleaning (all 16 weeks)?

Each cleaned row represents one delivered purchase. A refunded purchase still counts once.

```sql
INSERT INTO m3_answers
SELECT 1,1,'Delivered orders',COUNT(*),0,'orders' FROM clean_orders;
```

## Q2

What is the **net GMV** (GMV minus refunds) by city since launch? Rank the cities.

Net GMV deducts the linked refund once. A delivery fee is not part of GMV.

```sql
INSERT INTO m3_answers
SELECT 2, ROW_NUMBER() OVER (ORDER BY SUM(net_gmv) DESC,city),
       CONCAT('#',RANK() OVER (ORDER BY SUM(net_gmv) DESC),' ',city),
       SUM(net_gmv),2,'INR'
FROM m3_launch GROUP BY city;
```

## Q3

What **share of orders** since launch are night orders (%)?

29,343 of 173,726 post-launch purchases were placed at night.

```sql
INSERT INTO m3_answers
SELECT 3,1,'Night order share',
       ROUND(100.0 * SUM(hour_band='night') / NULLIF(COUNT(*),0),2),2,'%'
FROM m3_launch;
```

## Q4

What is the **average order value** (GMV) of night orders and of day orders since launch?

Divide gross merchandise value by delivered orders in each band. Discounts and fees are separate.

```sql
INSERT INTO m3_answers
SELECT 4,IF(hour_band='night',1,2),CONCAT(hour_band,' AOV'),
       ROUND(AVG(gmv),2),2,'INR/order'
FROM m3_launch GROUP BY hour_band;
```

## Q5

What is the **on-time %** (delivered within the promised minutes) for night and for day orders since launch?

23,566 of 29,343 night orders and 96,136 of 144,383 day orders met the promise. Use the promised minutes on each order.

```sql
INSERT INTO m3_answers
SELECT 5,IF(hour_band='night',1,2),CONCAT(hour_band,' on time'),
       ROUND(100.0 * SUM(delivered_minutes <= promised_minutes) / COUNT(*),2),2,'%'
FROM m3_launch GROUP BY hour_band;
```

## Q6

What is the **contribution margin per order** for night and for day orders since launch (net revenue after discounts, minus rider cost, packaging and night store cost, including store-nights with no orders)?

The 16 enabled stores incurred 896 store-nights × ₹2,300 = ₹2,060,800. Zero store-nights were empty in v1.1. The setup includes their cost even if demand is zero.

```sql
INSERT INTO m3_answers
SELECT 6,IF(hour_band='night',1,2),CONCAT(hour_band,' margin'),
       ROUND(SUM(total_cm)/NULLIF(SUM(orders_n),0),2),2,'INR/order'
FROM m3_margin GROUP BY hour_band;
```

## Q7

Which **city** has the most negative contribution margin per night order?

Rank the four cities by contribution per night order. Ranking by total loss would give a different result.

```sql
INSERT INTO m3_answers
WITH ranked AS (
  SELECT city, total_cm/orders_n AS cm_per_order,
         RANK() OVER (ORDER BY total_cm/orders_n) AS position_n
  FROM m3_margin WHERE hour_band='night' AND orders_n>0
)
SELECT 7,ROW_NUMBER() OVER (ORDER BY city),city,ROUND(cm_per_order,2),2,'INR/order'
FROM ranked WHERE position_n=1;
```

## Q8

What is the **night repeat rate**: of customers with at least one night order since launch, what % placed 2 or more?

7,687 of 8,968 night buyers ordered at night at least twice. This measures repeat behaviour, not the causal effect of free delivery.

```sql
INSERT INTO m3_answers
SELECT 8,1,'Night repeat rate',ROUND(100.0*SUM(n>=2)/NULLIF(COUNT(*),0),2),2,'%'
FROM (
  SELECT customer_id, COUNT(*) AS n FROM m3_launch
  WHERE hour_band='night' GROUP BY customer_id
) AS night_buyers;
```

## Q9

What is the **refund rate** (refunded GMV as % of GMV) for night and for day orders since launch?

The numerator is the positive refund amount linked to each original purchase. The denominator is gross GMV.

```sql
INSERT INTO m3_answers
SELECT 9,IF(hour_band='night',1,2),CONCAT(hour_band,' refund rate'),
       ROUND(100.0*SUM(refund_amount)/NULLIF(SUM(gmv),0),2),2,'%'
FROM m3_launch GROUP BY hour_band;
```

## Q10

How many **duplicate order rows** did you remove?

340,249 original rows less 336,547 distinct normalized events. Test orders and cancellations are excluded later.

```sql
INSERT INTO m3_answers
SELECT 10,1,'Duplicate rows removed',
       (SELECT COUNT(*) FROM raw_orders)-(SELECT COUNT(*) FROM m1_events),0,'rows';
```

## Q11

How many **raw rows** have timestamps stamped in UTC?

Count the Z suffix on every original timestamp before conversion or deduplication.

```sql
INSERT INTO m3_answers
SELECT 11,1,'UTC-stamped raw rows',COUNT(*),0,'rows'
FROM raw_orders WHERE RIGHT(created_at,1)='Z';
```

## Q12

Experiment: how many **night orders per assigned user** did the free-delivery group and the control group place since launch, and what is the % lift?

Free delivery had 15,754 orders across 21,098 users. Control had 13,589 across 20,902. Relative lift equals 100 × (free rate ÷ control rate − 1). Use unrounded rates. Statistical uncertainty is assessed separately in M4.

```sql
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
```

## Display

```sql
SELECT CONCAT('Q',q) AS question,
       GROUP_CONCAT(CONCAT(metric,' = ',FORMAT(amount,places,'en_US'),' ',unit)
                    ORDER BY seq_no SEPARATOR ' | ') AS answer
FROM m3_answers GROUP BY q ORDER BY q;
```

