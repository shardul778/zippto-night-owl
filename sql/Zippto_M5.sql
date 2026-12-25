-- Zippto v1.1 / Tableau Public / MySQL 8. Run after M1 and M2.
-- This file refreshes the dashboard view only. No M3 or M4 temporary tables needed.
-- The reporting window is the eight weeks since launch (28 Sep to 22 Nov 2026 IST).
USE zippto_v11;

-- Verify the calendar. An order-level export alone cannot represent idle store-nights.
-- For v1.1 this must return 896 and 0.
SELECT COUNT(*) AS store_nights,SUM(night_orders=0) AS empty_nights FROM m2_store_nights;

-- One row per delivered order. Only a pseudonymous customer key leaves MySQL.
-- Allocate store costs in M2 BEFORE filtering. Each purchaser retains a stable key.
CREATE OR REPLACE VIEW m5_tableau AS
SELECT m.city AS City, m.store_id AS Store,
       IF(m.hour_band='night','Night','Day') AS Band,
       CONCAT('W',1+FLOOR(DATEDIFF(m.service_date,'2026-09-28')/7)) AS StudyWeek,
       CASE a.experiment_group WHEN 'control' THEN 'Control'
                               WHEN 'free_delivery' THEN 'Free delivery' END AS Experiment,
       DENSE_RANK() OVER (ORDER BY m.customer_id) AS Buyer,
       1 AS Orders, m.gmv AS GMV,
       ROUND(m.contribution,10) AS Margin,
       IF(e.delivered_minutes<=e.promised_minutes,1,0) AS OnTime,
       m.ist_hour AS ISTHour,
       m.discount AS Discount,m.delivery_fee AS Fee,m.rider_cost AS Rider,
       m.packaging_cost AS Packaging,ROUND(m.store_cost,10) AS StoreCost,
       m.refund_amount AS Refund
FROM m2_orders m
JOIN m1_events e ON e.order_id=m.order_id
JOIN raw_experiment_assignment a ON a.customer_id=m.customer_id;

-- Snapshot once for all checks. This temporary copy disappears on disconnect.
SET @m5_old_notes=@@SESSION.sql_notes;
SET SESSION sql_notes=0;
DROP TEMPORARY TABLE IF EXISTS tmp_zippto_m5;
SET SESSION sql_notes=@m5_old_notes;
CREATE TEMPORARY TABLE tmp_zippto_m5 AS SELECT * FROM m5_tableau;

-- Result 2. Check for dropped rows, missing groups and unexpected costs.
SELECT COUNT(*) AS delivered_orders,COUNT(DISTINCT Buyer) AS buyers,
 COUNT(DISTINCT StudyWeek) AS weeks_present,COUNT(DISTINCT City) AS cities,
 SUM(Experiment IS NULL OR Margin IS NULL) AS missing_values,
 ROUND(SUM(StoreCost),2) AS fixed_cost,ROUND(SUM(Margin),2) AS contribution
FROM tmp_zippto_m5;

-- Result 3. Six KPIs for all, day and night. First group by buyer WITHIN the slice.
-- The dashboard must recalculate distinct buyers when any filter changes.
WITH per_buyer AS (
 SELECT IF(s.id=1,'All',Band) AS scope_name,Buyer, COUNT(*) AS n,SUM(GMV) AS gross,
        SUM(Margin) AS cm,SUM(OnTime) AS punctual
 FROM tmp_zippto_m5 CROSS JOIN (SELECT 1 AS id UNION ALL SELECT 2) s
 GROUP BY IF(s.id=1,'All',Band),Buyer
)
SELECT scope_name,SUM(n) AS orders_n,SUM(gross) AS gmv_inr,
 ROUND(SUM(gross)/SUM(n),2) AS aov_inr,ROUND(SUM(cm)/SUM(n),2) AS margin_per_order,
 ROUND(100.0*SUM(n>=2)/COUNT(*),2) AS repeat_pct,
 ROUND(100.0*SUM(punctual)/SUM(n),2) AS on_time_pct
FROM per_buyer GROUP BY scope_name ORDER BY scope_name;

-- Result 4. Export this entire grid only if you need to regenerate the CSV.
-- Turn off the Workbench row limit first. Verify exactly 173726 data rows.
SELECT * FROM tmp_zippto_m5 ORDER BY City,Store,StudyWeek,Band,Buyer,GMV,Margin,OnTime,ISTHour;
