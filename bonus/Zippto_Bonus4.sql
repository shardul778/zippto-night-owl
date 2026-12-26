-- Zippto Night Owl | Bonus 4 | Can fewer overnight stores break even?
-- MySQL 8.0, Zippto v1.1, after M1. Open in Workbench and run the whole file.
-- Seven grids. Check the first grid before using any results.
-- Only session-local temporary tables are created or removed. Safe to rerun.
-- All monetary values are INR. Days use IST. All projections cover the same 56 nights.
-- The scenario is a stress test. It does not identify which sites can be closed.

USE zippto_v11;
SET @b4_notes=@@SESSION.sql_notes;
SET SESSION sql_notes=0;
DROP TEMPORARY TABLE IF EXISTS b4_cal,b4_ref,b4_n,b4_paid,b4_arm,b4_load,b4_cap,
 b4_city,b4_case,b4_pilot,b4_test,b4_flag;
SET SESSION sql_notes=@b4_notes;

-- B4.1. Construct the entire store calendar so even an idle night incurs cost.
CREATE TEMPORARY TABLE b4_cal AS
WITH RECURSIVE dates(d) AS (
 SELECT DATE('2026-09-28') UNION ALL SELECT d+INTERVAL 1 DAY FROM dates WHERE d<'2026-11-22'
)
SELECT s.city,s.store_id,d,c.store_night AS cost
FROM raw_stores s CROSS JOIN dates CROSS JOIN raw_costs c
WHERE s.night_enabled='True';

-- M1 normalised IST and deduplicated events. Match refunds across the full file.
CREATE TEMPORARY TABLE b4_ref AS
SELECT LEFT(order_id,CHAR_LENGTH(order_id)-2) AS original_id,customer_id,store_id,
       -SUM(gmv) AS refund
FROM m1_events WHERE is_test='False' AND status='REFUNDED'
GROUP BY LEFT(order_id,CHAR_LENGTH(order_id)-2),customer_id,store_id;
CREATE INDEX b4_ref_key ON b4_ref(original_id);

-- Use the same cost formula as M2. Do not subtract the store charge here.
CREATE TEMPORARY TABLE b4_n AS
SELECT e.order_id,e.customer_id,e.city,e.store_id,DATE(e.placed_ist) AS d,
 HOUR(e.placed_ist) AS hr,e.gmv,e.discount,e.delivery_fee AS fee,
 (e.delivered_minutes<=e.promised_minutes) AS on_time,
 a.experiment_group AS arm,h.rider_cost_per_order AS rider,
 COALESCE(f.refund,0) AS refund,
 CAST(c.goods_rate*COALESCE(f.refund,0) AS DECIMAL(18,6)) AS refund_effect,
 CAST(c.goods_rate*(e.gmv-e.discount)+e.delivery_fee-h.rider_cost_per_order-c.packaging
      AS DECIMAL(18,6)) AS pre
FROM m1_events e
JOIN raw_experiment_assignment a ON a.customer_id=e.customer_id
JOIN raw_cost_rider_by_hour h ON h.`hour`=HOUR(e.placed_ist)
CROSS JOIN raw_costs c
LEFT JOIN b4_ref f ON f.original_id=e.order_id AND f.customer_id=e.customer_id AND f.store_id=e.store_id
WHERE e.is_test='False' AND e.status='DELIVERED' AND HOUR(e.placed_ist)<4
 AND e.placed_ist >= '2026-09-28' AND e.placed_ist < '2026-11-23';

-- Include non-buyers in both assignment denominators. Check city consistency.
CREATE TEMPORARY TABLE b4_arm AS
SELECT c.city,COUNT(*) AS people,COUNT(DISTINCT a.customer_id) AS unique_people,
 SUM(a.experiment_group='control') AS controls
FROM raw_experiment_assignment a JOIN raw_customers c ON c.customer_id=a.customer_id
GROUP BY c.city;
CREATE TEMPORARY TABLE b4_paid AS
SELECT n.city,COUNT(*) AS orders_n,SUM(n.pre) AS pre_all,SUM(n.refund_effect) AS adj_all,
 SUM(n.arm='control') AS paid_n,SUM(IF(n.arm='control',n.pre,0)) AS paid_pre,
 SUM(IF(n.arm='control',n.refund_effect,0)) AS paid_adj,
 SUM(IF(c.city=n.city,0,1)) AS city_errors
FROM b4_n n LEFT JOIN raw_customers c ON c.customer_id=n.customer_id GROUP BY n.city;

-- B4.4. Observed workload, including quiet nights. P95 uses Excel PERCENTILE.INC.
CREATE TEMPORARY TABLE b4_load AS
SELECT a.city,a.store_id,a.d,a.cost,COALESCE(o.orders_n,0) AS n,COALESCE(o.timely,0) AS timely
FROM b4_cal a LEFT JOIN (
 SELECT store_id,d,COUNT(*) AS orders_n,SUM(on_time) AS timely FROM b4_n GROUP BY store_id,d
) o ON o.store_id=a.store_id AND o.d=a.d;

CREATE TEMPORARY TABLE b4_cap AS
WITH ranked AS (
 SELECT city,store_id,d,cost,n,
 ROW_NUMBER() OVER(PARTITION BY city ORDER BY n,store_id,d) AS rn,
 1+0.95*(COUNT(*) OVER(PARTITION BY city)-1) AS pos95 FROM b4_load
)
SELECT city,COUNT(DISTINCT d) AS nights,COUNT(DISTINCT store_id) AS sites,
 SUM(cost) AS fixed,MAX(cost) AS unit_cost,MAX(n) AS peak,
 SUM(CASE WHEN rn=FLOOR(pos95) THEN n*(1-(pos95-FLOOR(pos95)))
          WHEN rn=CEIL(pos95) THEN n*(pos95-FLOOR(pos95)) ELSE 0 END) AS p95
FROM ranked GROUP BY city;

-- Scale actual paid-arm orders and contribution by assignment counts within each city.
-- No extra fee is added. The experiment already reflects fee-related demand changes.
CREATE TEMPORARY TABLE b4_city AS
SELECT h.*,a.people,a.controls,o.orders_n,o.pre_all,o.adj_all,o.paid_n,o.paid_pre,o.paid_adj,
 CAST(a.people AS DECIMAL(24,14))/NULLIF(a.controls,0) AS factor
FROM b4_cap h JOIN b4_arm a USING(city) JOIN b4_paid o USING(city);

-- B4.2 and B4.3. All 32 cases assume no extra lost orders, full cost savings
-- from removed overnight shifts, and no additional rider cost. Fee mix changes separately.
CREATE TEMPORARY TABLE b4_case AS
WITH base AS (
 SELECT c.*,f.policy,k.open_n,
 IF(f.policy='Current',orders_n,paid_n*factor) AS demand,
 IF(f.policy='Current',pre_all,paid_pre*factor) AS pre,
 IF(f.policy='Current',adj_all,paid_adj*factor) AS adjustment
 FROM b4_city c
 CROSS JOIN (SELECT 'Current' AS policy UNION ALL SELECT 'Standard 25') f
 CROSS JOIN (SELECT 1 AS open_n UNION ALL SELECT 2 UNION ALL SELECT 3 UNION ALL SELECT 4) k
), costs AS (
 SELECT base.*,open_n*nights*unit_cost AS remaining,
 CAST(demand AS DECIMAL(32,14))/(open_n*nights) AS workload FROM base
)
SELECT costs.*,pre-remaining AS net,
 CASE WHEN workload>peak THEN 'Above peak' WHEN workload>p95 THEN 'Above P95'
      ELSE 'Within P95' END AS workload_check
FROM costs;

CREATE TEMPORARY TABLE b4_pilot AS
SELECT * FROM b4_case WHERE policy='Standard 25'
 AND open_n=IF(city IN ('Hyderabad','Gurugram'),3,4);

-- Reconcile the test database with known v1.1 totals. Any mismatch needs investigation.
CREATE TEMPORARY TABLE b4_test AS
SELECT n.*,l.*,a.*,o.*,p.* FROM
(SELECT COUNT(*) AS orders_n,COUNT(DISTINCT order_id) AS unique_orders,
 COUNT(pre) AS valid_pre,SUM(pre) AS pre_sum,SUM(refund_effect) AS adj,
 MIN(rider) AS min_rider,MAX(rider) AS max_rider,COUNT(DISTINCT hr) AS hours_n,
 SUM(IF((arm='control' AND fee=25) OR (arm='free_delivery' AND fee=0),0,1)) AS fee_errors,
 SUM(pre<0) AS negative_n,SUM(arm='control') AS paid_orders,COUNT(on_time) AS timed FROM b4_n) n
CROSS JOIN (SELECT COUNT(*) AS store_nights,COUNT(DISTINCT store_id) AS stores,
 COUNT(DISTINCT d) AS nights,SUM(n=0) AS idle,SUM(n) AS matched,SUM(cost) AS fixed,
 MIN(cost) AS min_cost,MAX(cost) AS max_cost FROM b4_load) l
CROSS JOIN (SELECT SUM(people) AS assigned,SUM(unique_people) AS uniques,SUM(controls) AS control_n FROM b4_arm) a
CROSS JOIN (SELECT SUM(city_errors) AS bad_city FROM b4_paid) o
CROSS JOIN (SELECT COUNT(*) AS cities,SUM(open_n) AS proposed,SUM(net) AS estimated,
 SUM(net-adjustment) AS estimated_adj FROM b4_pilot) p;
CREATE TEMPORARY TABLE b4_flag AS
SELECT IF(orders_n=29343 AND unique_orders=orders_n AND matched=orders_n AND valid_pre=orders_n
 AND stores=16 AND nights=56 AND store_nights=896 AND idle=0 AND timed=orders_n
 AND min_cost=2300 AND max_cost=2300 AND fixed=2060800 AND hours_n=4
 AND min_rider=58 AND max_rider=58 AND fee_errors=0 AND negative_n=3992
 AND assigned=42000 AND uniques=42000 AND control_n=20902 AND paid_orders=13589 AND bad_city=0
 AND ROUND(pre_sum-fixed,2)=-631513.43 AND ROUND(adj,2)=83379.62
 AND cities=4 AND proposed=14 AND ROUND(estimated,0)=-110429 AND ROUND(estimated_adj,0)=-188421,
 'PASS','CHECK DATA') AS validation,t.* FROM b4_test t;

-- GRID 1 | One row. All Cities. The pilot column models 56 nights under the test policy. Grid 3 includes the riskier two-store case.
SELECT validation,orders_n AS night_orders,ROUND(pre_sum-fixed,2) AS actual_inr,
 ROUND(estimated,2) AS pilot_inr,ROUND(estimated_adj,2) AS pilot_refund_inr,
 ROUND(estimated-pre_sum+fixed,2) AS improvement_inr,stores,nights,store_nights,idle,
 ROUND(pre_sum/orders_n,2) AS pre_per_order,ROUND(fixed/orders_n,2) AS cost_per_order,
 ROUND((pre_sum-fixed)/orders_n,2) AS margin_per_order,
 ROUND((pre_sum-fixed-adj)/orders_n,2) AS adjusted_margin_per_order,
 ROUND(adj,2) AS optional_refund_cost,negative_n,assigned,control_n,paid_orders
FROM b4_flag;

-- GRID 2 | Proposed 4/3/3/4 layout. Thresholds change ONE assumption at a time.
-- NULL = no cut, or no room for extra rider expense. Retention above 100% needs growth.
SELECT city,open_n AS proposed_stores,ROUND(workload,2) AS orders_store_night,p95,peak,
 workload_check,ROUND(net/nights,2) AS inr_night,ROUND(net,2) AS inr_56_nights,
 ROUND((net-adjustment)/nights,2) AS adjusted_inr_night,
 ROUND(100*remaining/NULLIF(pre,0),2) AS break_even_retention_pct,
 CASE WHEN sites>open_n THEN ROUND(100*GREATEST(0,fixed-pre)/(fixed-remaining),2) END AS min_saved_pct,
 CASE WHEN sites>open_n AND net>=0 THEN ROUND(net/NULLIF(demand,0),2) END AS extra_rider_limit
FROM b4_pilot ORDER BY city;

-- GRID 3 | All store counts. Required demand assumes constant average contribution.
SELECT city,policy,open_n,ROUND(net/nights,2) AS inr_night,ROUND(net,2) AS inr_56_nights,
 ROUND(workload,2) AS orders_store_night,p95,peak,workload_check,
 CEIL(unit_cost*demand/NULLIF(pre,0)) AS whole_orders_store_night_to_break_even,
 ROUND(100*remaining/NULLIF(pre,0),2) AS break_even_retention_pct,
 CASE WHEN sites>open_n THEN ROUND(100*GREATEST(0,fixed-pre)/(fixed-remaining),2) END AS min_saved_pct,
 CASE WHEN net>=0 THEN ROUND(net/NULLIF(demand,0),2) END AS extra_rider_limit
FROM b4_case ORDER BY city,policy,open_n DESC;

-- GRID 4 | Source figures for Excel. Multiply control figures by people / controls once.
SELECT city,nights,sites,unit_cost,people,controls,orders_n,pre_all,adj_all,
 paid_n,paid_pre,paid_adj,p95,peak FROM b4_city ORDER BY city;

-- GRID 5 | On-time rate by observed nightly workload. Compare within city.
-- Rate uses all orders in the band. No causal effect is implied.
SELECT city,CASE WHEN n=0 THEN 'Idle' WHEN n<=20 THEN '01-20' WHEN n<=30 THEN '21-30'
 WHEN n<=40 THEN '31-40' WHEN n<=50 THEN '41-50' ELSE '51+' END AS orders_per_store_night,
 COUNT(*) AS store_nights,SUM(n) AS delivered,ROUND(100*SUM(timely)/NULLIF(SUM(n),0),2) AS on_time_pct
FROM b4_load GROUP BY city,orders_per_store_night ORDER BY city,MIN(n);

-- GRID 6 | B4.5. All four night hours. Hourly store savings are unknown.
SELECT hr AS ist_hour,COUNT(*) AS orders_n,MIN(rider) AS rider_min,MAX(rider) AS rider_max,
 ROUND(SUM(pre),2) AS contribution_before_store,ROUND(AVG(pre),2) AS pre_per_order,
 ROUND(AVG(gmv),2) AS avg_basket,ROUND(100*AVG(on_time),2) AS on_time_pct,
 ROUND(100*SUM(refund)/NULLIF(SUM(gmv),0),2) AS refund_pct
FROM b4_n GROUP BY hr ORDER BY hr;

-- GRID 7 | After-discount basket, before optional refunds and before fixed costs.
-- Negative contributions are descriptive, not guaranteed savings from refusing orders.
SELECT fee,COUNT(*) AS orders_n,SUM(pre<0) AS loss_orders,
 ROUND(SUM(IF(pre<0,pre,0)),2) AS loss_inr,
 ROUND(100*SUM(ABS(IF(pre<0,pre,0)))/ABS(t.pre_sum-t.fixed),2) AS pct_of_net_loss,
 CEIL(100*(MAX(rider)+MAX(c.packaging)-fee)/MAX(c.goods_rate))/100 AS min_basket_inr
FROM b4_n CROSS JOIN raw_costs c CROSS JOIN b4_test t
GROUP BY fee,t.pre_sum,t.fixed ORDER BY fee;
