-- Zippto v1.1 | MySQL 8 | Use after 01_import.sql.
-- Run 1-3 first. Then 4-6. Then 7-11. Stop on any error or failed check.
-- Run creation steps once. No updates or deletes to the seven raw tables.
USE zippto_v11;

-- 1. Import check. Expect 7 PASS rows. These are counts, not content checks.
WITH counts_by_table AS (
 SELECT 'orders' AS source_name, COUNT(*) AS actual_n, 340249 AS expected_n FROM raw_orders
 UNION ALL SELECT 'customers',COUNT(*),42000 FROM raw_customers
 UNION ALL SELECT 'stores',COUNT(*),28 FROM raw_stores
 UNION ALL SELECT 'riders',COUNT(*),240 FROM raw_riders
 UNION ALL SELECT 'assignment',COUNT(*),42000 FROM raw_experiment_assignment
 UNION ALL SELECT 'hourly costs',COUNT(*),24 FROM raw_cost_rider_by_hour
 UNION ALL SELECT 'cost sheet',COUNT(*),1 FROM raw_costs
)
SELECT *,IF(actual_n=expected_n,'PASS','FAIL') AS result FROM counts_by_table;

-- 2. Inspect examples, status, repeated IDs, source time and city variants.
SELECT * FROM raw_orders ORDER BY raw_id LIMIT 10;
SELECT status,is_test,COUNT(*) AS raw_n FROM raw_orders GROUP BY status,is_test;
SELECT COUNT(*) AS raw_n,COUNT(DISTINCT order_id) AS ids,
 COUNT(*)-COUNT(DISTINCT order_id) AS excess_rows,
 SUM(RIGHT(created_at,1)='Z') AS raw_utc_rows FROM raw_orders;
SELECT source_system,RIGHT(created_at,1)='Z' AS has_z,COUNT(*) AS raw_n
FROM raw_orders GROUP BY source_system,RIGHT(created_at,1)='Z';
SELECT CONCAT('[',o.city,']') AS raw_label,s.city AS standard_city,COUNT(*) AS raw_n
FROM raw_orders o LEFT JOIN raw_stores s ON o.store_id=s.store_id
GROUP BY CONCAT('[',o.city,']'),s.city ORDER BY standard_city,raw_label;

-- 3. Missing promo is allowed. Missing minutes are expected only outside deliveries.
SELECT SUM(promo_code IS NULL) AS no_promo,
 SUM(delivered_minutes IS NULL) AS missing_minutes,
 SUM(status='DELIVERED' AND delivered_minutes IS NULL) AS missing_on_deliveries,
 SUM(order_id IS NULL OR created_at IS NULL OR gmv IS NULL OR status IS NULL
 OR is_test IS NULL OR discount IS NULL OR delivery_fee IS NULL
 OR promised_minutes IS NULL OR city IS NULL OR source_system IS NULL) AS required_missing
FROM raw_orders;
-- Expect 280899, 18921, 0, 0.
SELECT o.is_test,SUM(c.customer_id IS NULL) AS missing_customer,
 SUM(a.customer_id IS NULL) AS missing_assignment,
 SUM(s.store_id IS NULL) AS missing_store,SUM(r.rider_id IS NULL) AS missing_rider
FROM raw_orders o
LEFT JOIN raw_customers c ON c.customer_id=o.customer_id
LEFT JOIN raw_experiment_assignment a ON a.customer_id=o.customer_id
LEFT JOIN raw_stores s ON s.store_id=o.store_id
LEFT JOIN raw_riders r ON r.rider_id=o.rider_id GROUP BY o.is_test;
-- False: 0,0,0,0. True: 917,917,0,0. Test records are excluded in step 7.
-- STOP HERE. Verify 7 PASS, 3702 excess rows, 102224 UTC rows and the checks above.

-- 4. Use the store city after checking the mapping above. Keep raw labels in raw_orders.
CREATE VIEW m1_city AS
SELECT o.*,s.city AS store_city FROM raw_orders o
LEFT JOIN raw_stores s ON s.store_id=o.store_id;

-- 5. Z = UTC. App timestamps without Z are treated as IST.
-- Exclude raw_id and source metadata from the comparison, keep business fields.
CREATE VIEW m1_local AS
SELECT order_id,customer_id,store_id,rider_id,store_city AS city,
 CASE WHEN RIGHT(created_at,1)='Z'
 THEN DATE_ADD(STR_TO_DATE(created_at,'%Y-%m-%dT%H:%i:%sZ'),INTERVAL 330 MINUTE)
 WHEN source_system='app' THEN STR_TO_DATE(created_at,'%Y-%m-%d %H:%i:%s')
 END AS placed_ist,
 status,gmv,discount,delivery_fee,promo_code,promised_minutes,delivered_minutes,is_test
FROM m1_city;

-- 6. Keep every distinct normalized event. Do not discard conflicting versions.
CREATE TABLE m1_events AS SELECT DISTINCT * FROM m1_local;
SELECT order_id,COUNT(*) AS versions FROM m1_events
GROUP BY order_id HAVING COUNT(*)>1;
SELECT COUNT(*) AS events_n,COUNT(DISTINCT order_id) AS unique_ids,
 SUM(placed_ist IS NULL OR city IS NULL) AS bad_time_or_city FROM m1_events;
-- STOP HERE. No conflicting IDs. Expect 336547, 336547, 0.

-- 7. Enforce unique event IDs, then remove test events.
ALTER TABLE m1_events ADD PRIMARY KEY (order_id);
CREATE VIEW m1_real AS SELECT * FROM m1_events WHERE is_test='False';

-- 8. Exclude cancellations. Retain refunds until matched.
CREATE VIEW m1_active AS SELECT * FROM m1_real WHERE status<>'CANCELLED';

-- 9. Link each refund to its delivered purchase. Never count it as a new order.
CREATE VIEW m1_refunds AS
SELECT LEFT(order_id,CHAR_LENGTH(order_id)-2) AS original_id,
 customer_id,store_id,-SUM(gmv) AS refund_amount
FROM m1_active WHERE status='REFUNDED'
GROUP BY LEFT(order_id,CHAR_LENGTH(order_id)-2),customer_id,store_id;
CREATE VIEW clean_orders AS
SELECT d.order_id,d.customer_id,d.store_id,d.rider_id,d.city,d.placed_ist,
 CASE WHEN HOUR(d.placed_ist)<4 THEN 'night' ELSE 'day' END AS hour_band,
 d.gmv,d.discount,d.delivery_fee,d.promo_code,d.promised_minutes,d.delivered_minutes,
 COALESCE(r.refund_amount,0) AS refund_amount,
 d.gmv-COALESCE(r.refund_amount,0) AS net_gmv
FROM m1_active d LEFT JOIN m1_refunds r
 ON r.original_id=d.order_id AND r.customer_id=d.customer_id AND r.store_id=d.store_id
WHERE d.status='DELIVERED';

-- 10. Each difference must be zero. Signed raw refunds cancel positive linked amounts.
CREATE VIEW m1_checks AS
SELECT 'Delivered orders' AS test_name,COUNT(*) AS actual_n,316981 AS expected_n FROM clean_orders
UNION ALL SELECT 'Repeated clean IDs',COUNT(*)-COUNT(DISTINCT order_id),0 FROM clean_orders
UNION ALL SELECT 'Night orders',COUNT(*),29343 FROM clean_orders WHERE hour_band='night'
UNION ALL SELECT 'Refunded purchases',COUNT(*),10005 FROM clean_orders WHERE refund_amount>0
UNION ALL SELECT 'Invalid refund rows',COUNT(*),0 FROM m1_active
 WHERE status='REFUNDED' AND (gmv>=0 OR RIGHT(order_id,2)<>'-R')
UNION ALL SELECT 'Invalid clean orders',COUNT(*),0 FROM clean_orders
 WHERE net_gmv<0 OR delivered_minutes IS NULL OR city IS NULL OR placed_ist IS NULL
UNION ALL SELECT 'Refund total INR',SUM(refund_amount),3374553.45 FROM clean_orders
UNION ALL SELECT 'Refund difference INR',SUM(refund_amount)+
 (SELECT SUM(gmv) FROM m1_active WHERE status='REFUNDED'),0 FROM clean_orders;
SELECT *,IF(actual_n=expected_n,'PASS','FAIL') AS result FROM m1_checks;

-- 11. Save the audit. Counts for checks and field corrections may overlap.
-- Refunds are folded into purchases, not discarded. Do not add all affected_n values.
CREATE VIEW m1_audit AS
SELECT 3 AS step_no,'Missing promo: kept as NULL' AS action_taken,
 COUNT(*) AS before_n,SUM(promo_code IS NULL) AS affected_n,COUNT(*) AS after_n FROM raw_orders
UNION ALL SELECT 3,'Missing minutes: keep non-deliveries',COUNT(*),SUM(delivered_minutes IS NULL),COUNT(*) FROM raw_orders
UNION ALL SELECT 3,'Missing customer or assignment: test rows only',COUNT(*),
 SUM(c.customer_id IS NULL OR a.customer_id IS NULL),COUNT(*) FROM raw_orders o
 LEFT JOIN raw_customers c ON c.customer_id=o.customer_id
 LEFT JOIN raw_experiment_assignment a ON a.customer_id=o.customer_id
UNION ALL SELECT 4,'Standardise city from store',COUNT(*),
 SUM(CAST(city AS BINARY)<>CAST(store_city AS BINARY)),COUNT(*) FROM m1_city
UNION ALL SELECT 5,'Convert UTC to IST',COUNT(*),SUM(RIGHT(created_at,1)='Z'),COUNT(*) FROM raw_orders
UNION ALL SELECT 6,'Collapse normalized duplicates',COUNT(*),
 COUNT(*)-(SELECT COUNT(*) FROM m1_events),(SELECT COUNT(*) FROM m1_events) FROM raw_orders
UNION ALL SELECT 7,'Exclude tests',COUNT(*),SUM(is_test='True'),(SELECT COUNT(*) FROM m1_real) FROM m1_events
UNION ALL SELECT 8,'Exclude cancellations',COUNT(*),SUM(status='CANCELLED'),(SELECT COUNT(*) FROM m1_active) FROM m1_real
UNION ALL SELECT 9,'Link refunds to purchases',COUNT(*),SUM(status='REFUNDED'),(SELECT COUNT(*) FROM clean_orders) FROM m1_active;
SELECT * FROM m1_audit ORDER BY step_no,action_taken;
SELECT * FROM clean_orders LIMIT 10;
