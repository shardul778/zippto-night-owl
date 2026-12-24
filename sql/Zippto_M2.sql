-- Zippto Night Owl v1.1 | M2 | MySQL 8 | Run this file in one Workbench tab.
-- Requires the completed Zippto_M1.sql. No import or M1 rerun needed.
-- Reruns replace only the M2 views below and rebuild two session-only summaries.
-- Amounts in INR. Only final display values are rounded to paise.
USE zippto_v11;

-- A. Confirm the cost sheet. Expect 0.22, 7 and 2300. Hours 0-3 cost 58.
SELECT * FROM raw_costs;
SELECT * FROM raw_cost_rider_by_hour ORDER BY `hour`;

-- B. Count every enabled store for every night, including nights with zero orders.
-- 56 nights from launch through the last day of the v1.1 study, inclusive.
CREATE OR REPLACE ALGORITHM=TEMPTABLE VIEW m2_store_nights AS
WITH RECURSIVE dates AS (
  SELECT DATE('2026-09-28') AS service_date
  UNION ALL
  SELECT DATE_ADD(service_date, INTERVAL 1 DAY)
  FROM dates WHERE service_date < '2026-11-22'
),
night_counts AS (
  SELECT store_id, DATE(placed_ist) AS service_date, COUNT(*) AS n
  FROM clean_orders
  WHERE placed_ist >= '2026-09-28' AND placed_ist < '2026-11-23'
    AND hour_band = 'night'
  GROUP BY store_id, DATE(placed_ist)
)
SELECT s.store_id, s.city, d.service_date, COALESCE(n.n,0) AS night_orders,
       c.store_night AS fixed_cost,
       CAST(c.store_night AS DECIMAL(24,12)) / NULLIF(n.n,0) AS cost_per_order
FROM raw_stores s
CROSS JOIN dates d
CROSS JOIN raw_costs c
LEFT JOIN night_counts n ON n.store_id=s.store_id AND n.service_date=d.service_date
WHERE s.night_enabled='True';

-- C. One row per post-launch delivered order. The time is already IST.
-- Primary definition follows the literal cost sheet. Second definition assumes
-- a refund reduces the goods base by its value. Fee and incurred costs stay paid.
CREATE OR REPLACE VIEW m2_revenue AS
SELECT o.order_id, o.customer_id, o.store_id, o.city, o.placed_ist,
       DATE(o.placed_ist) AS service_date, HOUR(o.placed_ist) AS ist_hour, o.hour_band,
       o.gmv, o.discount, o.refund_amount, o.net_gmv, o.delivery_fee,
       c.goods_rate * (o.gmv-o.discount) + o.delivery_fee AS net_revenue,
       c.goods_rate * (o.net_gmv-o.discount) + o.delivery_fee AS adjusted_revenue,
       h.rider_cost_per_order AS rider_cost, c.packaging AS packaging_cost,
       CASE WHEN o.hour_band='night' THEN n.cost_per_order ELSE 0 END AS store_cost
FROM clean_orders o
CROSS JOIN raw_costs c
LEFT JOIN raw_cost_rider_by_hour h ON h.`hour`=HOUR(o.placed_ist)
LEFT JOIN m2_store_nights n ON o.hour_band='night' AND n.store_id=o.store_id
                          AND n.service_date=DATE(o.placed_ist)
WHERE o.placed_ist >= '2026-09-28' AND o.placed_ist < '2026-11-23';

CREATE OR REPLACE VIEW m2_orders AS
SELECT r.*,
       net_revenue-rider_cost-packaging_cost AS before_store,
       net_revenue-rider_cost-packaging_cost-store_cost AS contribution,
       adjusted_revenue-rider_cost-packaging_cost-store_cost AS adjusted_contribution
FROM m2_revenue r;

-- D. Build small summaries once per run. Reuse them for the report queries.
-- An empty store-night has no order or hour. Give it a separate cost-only row
-- with NULL hour. It affects totals but never the order count.
-- Only suppress the harmless first-run "temporary table missing" notes.
SET @zippto_original_notes = @@SESSION.sql_notes;
SET SESSION sql_notes = 0;
DROP TEMPORARY TABLE IF EXISTS tmp_zippto_m2_hour, tmp_zippto_m2_calendar;
SET SESSION sql_notes = @zippto_original_notes;
CREATE TEMPORARY TABLE tmp_zippto_m2_hour AS
SELECT city, store_id, hour_band, ist_hour, COUNT(*) AS orders_n,
       SUM(gmv) AS gmv, SUM(discount) AS discounts, SUM(refund_amount) AS refunds,
       SUM(delivery_fee) AS fees, SUM(net_revenue) AS revenue,
       SUM(rider_cost) AS rider, SUM(packaging_cost) AS packaging,
       SUM(store_cost) AS store_cost, SUM(before_store) AS before_store,
       SUM(contribution) AS cm, SUM(adjusted_contribution) AS adj_cm,
       SUM(rider_cost IS NULL OR store_cost IS NULL OR contribution IS NULL
           OR adjusted_contribution IS NULL) AS missing_costs
FROM m2_orders GROUP BY city,store_id,hour_band,ist_hour
UNION ALL
SELECT city,store_id,'night',NULL,0, 0,0,0,0,0,0,0,
       SUM(fixed_cost),0,-SUM(fixed_cost),-SUM(fixed_cost),0
FROM m2_store_nights WHERE night_orders=0 GROUP BY city,store_id;


CREATE TEMPORARY TABLE tmp_zippto_m2_calendar AS
SELECT COUNT(*) AS store_nights,COUNT(DISTINCT store_id) AS stores,
       COUNT(DISTINCT service_date) AS nights,SUM(night_orders=0) AS empty_nights,
       SUM(night_orders) AS linked_orders,SUM(fixed_cost) AS total_fixed
FROM m2_store_nights;

-- E. Validation. Compare totals independently, including a flat INR 58 night rate.
-- If any FAIL appears, investigate before using the report. Expected only for v1.1.
SELECT * FROM tmp_zippto_m2_calendar;
WITH totals AS (
 SELECT SUM(orders_n) AS n, SUM(IF(hour_band='night',orders_n,0)) AS night_n,
        SUM(missing_costs) AS missing_n, SUM(store_cost) AS allocated,
        SUM(IF(hour_band='night',rider,0)) AS night_rider,
        SUM(IF(hour_band='day',store_cost,0)) AS day_fixed,
        SUM(packaging) AS pack_total, SUM(cm) AS cm, SUM(adj_cm) AS adj_cm,
        SUM(gmv) AS gross, SUM(discounts) AS discounts, SUM(fees) AS fees,
        SUM(refunds) AS refunds, SUM(rider) AS rider
 FROM tmp_zippto_m2_hour
)
SELECT IF(n=173726 AND night_n=29343 AND linked_orders=night_n,'PASS','FAIL') AS order_counts,
       IF(stores=16 AND nights=56 AND store_nights=896,'PASS','FAIL') AS calendar_check,
       IF(total_fixed=2060800 AND ABS(allocated-total_fixed)<0.005 AND day_fixed=0,'PASS','FAIL') AS fixed_cost_check,
       IF(missing_n=0 AND night_rider=58*night_n AND pack_total=7*n,'PASS','FAIL') AS cost_check,
       IF(ABS(cm-(0.22*(gross-discounts)+fees-rider-pack_total-total_fixed))<0.005,
          'PASS','FAIL') AS margin_check,
       IF(ABS(adj_cm-(cm-0.22*refunds))<0.005,'PASS','FAIL') AS refund_check
FROM totals CROSS JOIN tmp_zippto_m2_calendar;

-- F. Q6. Day vs night. Total revenue and costs, then margin per delivered order.
SELECT hour_band,SUM(orders_n) AS orders_n,SUM(gmv) AS gmv,SUM(discounts) AS discounts,
       SUM(refunds) AS refunds,SUM(fees) AS delivery_fees,ROUND(SUM(revenue),2) AS net_revenue,
       SUM(rider) AS rider_cost,SUM(packaging) AS packaging_cost,ROUND(SUM(store_cost),2) AS store_cost,
       ROUND(SUM(cm),2) AS total_cm,ROUND(SUM(cm)/NULLIF(SUM(orders_n),0),2) AS cm_per_order,
       ROUND(SUM(adj_cm),2) AS adjusted_total_cm,
       ROUND(SUM(adj_cm)/NULLIF(SUM(orders_n),0),2) AS adjusted_cm_per_order
FROM tmp_zippto_m2_hour GROUP BY hour_band ORDER BY hour_band;

-- G. M2 city and hour-band build-up. All money columns here are per order.
WITH city_totals AS (
 SELECT city,hour_band,SUM(orders_n) AS n,SUM(gmv) AS g,SUM(discounts) AS d,
        SUM(fees) AS f,SUM(revenue) AS rev,SUM(rider) AS r,SUM(packaging) AS p,
        SUM(store_cost) AS fixed_amount,SUM(cm) AS cm,SUM(adj_cm) AS adj_cm
 FROM tmp_zippto_m2_hour GROUP BY city,hour_band
)
SELECT city,hour_band,n AS orders_n,ROUND(g/NULLIF(n,0),2) AS gmv_per_order,
       ROUND(d/NULLIF(n,0),2) AS discount_per_order,ROUND(f/NULLIF(n,0),2) AS fee_per_order,
       ROUND(rev/NULLIF(n,0),2) AS revenue_per_order,ROUND(r/NULLIF(n,0),2) AS rider_per_order,
       ROUND(p/NULLIF(n,0),2) AS packaging_per_order,ROUND(fixed_amount/NULLIF(n,0),2) AS store_per_order,
       ROUND(cm/NULLIF(n,0),2) AS cm_per_order,ROUND(adj_cm/NULLIF(n,0),2) AS adjusted_cm_per_order
FROM city_totals ORDER BY hour_band,city;

-- H. Q7. Rank by unrounded margin per order, most negative first.
SELECT city,SUM(orders_n) AS night_orders,ROUND(SUM(cm),2) AS total_cm,
       ROUND(SUM(cm)/SUM(orders_n),2) AS cm_per_order,
       ROUND(SUM(adj_cm)/SUM(orders_n),2) AS adjusted_cm_per_order
FROM tmp_zippto_m2_hour WHERE hour_band='night'
GROUP BY city HAVING SUM(orders_n)>0 ORDER BY SUM(cm)/SUM(orders_n),city;

-- I. Hourly breakdown by city. Show only observed hours and any empty-night costs.
SELECT city,hour_band,ist_hour,SUM(orders_n) AS orders_n,
       SUM(gmv) AS gmv,SUM(discounts) AS discounts,SUM(fees) AS fees,
       ROUND(SUM(revenue),2) AS net_revenue,SUM(rider) AS rider_cost,
       SUM(packaging) AS packaging_cost,ROUND(SUM(store_cost),2) AS store_cost,
       ROUND(SUM(cm),2) AS total_cm,ROUND(SUM(cm)/NULLIF(SUM(orders_n),0),2) AS cm_per_order,
       ROUND(SUM(adj_cm)/NULLIF(SUM(orders_n),0),2) AS adjusted_cm_per_order
FROM tmp_zippto_m2_hour GROUP BY city,hour_band,ist_hour ORDER BY city,ist_hour;

-- Read the fixed rate and time span directly from the calendar.
SELECT total_fixed/NULLIF(store_nights,0), nights, store_nights
INTO @zippto_rate, @zippto_days, @zippto_store_days FROM tmp_zippto_m2_calendar;

-- J. Store drill-down. Break-even assumes the same product mix, fees, discounts
-- and unit costs. NULL means extra volume cannot cover fixed cost at this mix.
SELECT city,store_id,SUM(orders_n) AS night_orders,ROUND(SUM(cm),2) AS total_cm,
       ROUND(SUM(cm)/NULLIF(SUM(orders_n),0),2) AS cm_per_order,
       ROUND(SUM(orders_n)/@zippto_days,2) AS avg_orders_per_night,
       CASE WHEN SUM(before_store)>0 THEN
       CEIL(@zippto_rate*SUM(orders_n)/SUM(before_store)) END AS break_even_orders_per_night
FROM tmp_zippto_m2_hour WHERE hour_band='night' GROUP BY city,store_id ORDER BY city,store_id;

-- K. Network-level break-even per store-night, using the overall night mix.
SELECT ROUND(SUM(orders_n)/@zippto_store_days,2) AS actual_avg_orders,
       ROUND(SUM(before_store)/NULLIF(SUM(orders_n),0),2) AS cm_before_store_per_order,
       CASE WHEN SUM(before_store)>0 THEN CEIL(@zippto_rate*SUM(orders_n)/SUM(before_store)) END AS break_even_orders,
       CASE WHEN SUM(adj_cm+store_cost)>0 THEN CEIL(@zippto_rate*SUM(orders_n)/SUM(adj_cm+store_cost)) END AS adjusted_break_even
FROM tmp_zippto_m2_hour WHERE hour_band='night';
-- The three m2_ views persist. Tables named tmp_zippto_ disappear on disconnect.
-- Re-run this entire file after reconnecting to rebuild the summaries.
