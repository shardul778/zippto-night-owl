-- Zippto Night Owl v1.1 | M4 | MySQL 8
-- Run the whole file on the connection with M1 and M2. M3 is not required.
-- All tables here are temporary. Rerun the file to refresh them.
-- Primary comparison = free delivery minus control. All 42,000 assignments count.
USE zippto_v11;
SET @m4_notes = @@SESSION.sql_notes;
SET SESSION sql_notes = 0;
DROP TEMPORARY TABLE IF EXISTS m4_nights,m4_pre,m4_people,m4_rates,m4_values,
 m4_stats,m4_effects,m4_strata,m4_check;
SET SESSION sql_notes = @m4_notes;

-- A. One row per delivered night order. M2 already uses IST, the launch date
-- and the cost sheet. The gross merchandise value is used for AOV.
CREATE TEMPORARY TABLE m4_nights AS
SELECT customer_id,order_id,gmv,delivery_fee,before_store,contribution,
       1 + FLOOR(DATEDIFF(service_date,'2026-09-28')/7) AS wk
FROM m2_orders WHERE hour_band='night';

-- The prior eight weeks are baseline observations, never treatment outcomes.
CREATE TEMPORARY TABLE m4_pre AS
SELECT customer_id,COUNT(*) AS pre_orders,SUM(gmv) AS pre_gmv
FROM clean_orders
WHERE placed_ist>='2026-08-03' AND placed_ist<'2026-09-28'
GROUP BY customer_id;

-- B. One row per randomized person. LEFT JOIN keeps customers with no orders.
CREATE TEMPORARY TABLE m4_people AS
SELECT a.customer_id,a.experiment_group AS arm,c.city,
       DATEDIFF('2026-09-28',c.signup_date) AS age_days,
       COALESCE(p.pre_orders,0) AS pre_orders,COALESCE(p.pre_gmv,0) AS pre_gmv,
       COALESCE(o.n,0) AS n, COALESCE(o.sales,0) AS sales,
       COALESCE(o.variable_cm,0) AS variable_cm,COALESCE(o.full_cm,0) AS full_cm,
       COALESCE(o.w1,0) AS w1, COALESCE(o.w2,0) AS w2,
       COALESCE(o.w3,0) AS w3, COALESCE(o.w4,0) AS w4,
       COALESCE(o.w5,0) AS w5, COALESCE(o.w6,0) AS w6,
       COALESCE(o.w7,0) AS w7, COALESCE(o.w8,0) AS w8
FROM raw_experiment_assignment a
LEFT JOIN raw_customers c ON a.customer_id=c.customer_id
LEFT JOIN m4_pre p ON a.customer_id=p.customer_id
LEFT JOIN (
  SELECT customer_id,COUNT(*) AS n,SUM(gmv) AS sales,
         SUM(before_store) AS variable_cm,SUM(contribution) AS full_cm,
         SUM(wk=1) AS w1,SUM(wk=2) AS w2,SUM(wk=3) AS w3,SUM(wk=4) AS w4,
         SUM(wk=5) AS w5,SUM(wk=6) AS w6,SUM(wk=7) AS w7,SUM(wk=8) AS w8
  FROM m4_nights GROUP BY customer_id
) o ON a.customer_id=o.customer_id;

-- C. Check group sizes, baseline activity, and actual fee exposure.
-- Split z = (observed free users - expected) / standard deviation under 50:50.
-- Result 1. A small absolute z is compatible with a 50:50 split.
SELECT COUNT(*) AS assigned,SUM(arm='free_delivery') AS free_users,
       SUM(arm='control') AS control_users,
       ROUND((SUM(arm='free_delivery')-COUNT(*)*0.5)/SQRT(COUNT(*)*0.25),4) AS split_z,
       ROUND(SUM(arm='free_delivery')*100.0/COUNT(*),3) AS free_pct
FROM m4_people;

-- Result 2. City distribution. Compare percentages within each group.
SELECT city,SUM(arm='control') AS control_users,
 ROUND(100.0*SUM(arm='control')/SUM(SUM(arm='control')) OVER (),2) AS control_pct,
 SUM(arm='free_delivery') AS free_users,
 ROUND(100.0*SUM(arm='free_delivery')/SUM(SUM(arm='free_delivery')) OVER (),2) AS free_pct
FROM m4_people GROUP BY city ORDER BY city;

-- Result 3. Reconcile buyers, order counts and fees.
SELECT arm,COUNT(*) AS assigned_users,SUM(n>0) AS night_buyers,
       SUM(n=0) AS no_night_purchase,SUM(n) AS night_orders,
       ROUND(AVG(n*1.0E0),6) AS orders_per_user,ROUND(SUM(full_cm),4) AS allocated_cm_inr
FROM m4_people GROUP BY arm ORDER BY arm;

-- D. Group-level ratios. Keep decimal precision until the result grids.
CREATE TEMPORARY TABLE m4_rates AS
SELECT arm,AVG(n*1.0E0) AS mean_n,
       SUM(sales)*1.0E0/SUM(n) AS aov, SUM(full_cm)*1.0E0/SUM(n) AS cm_per_order
FROM m4_people GROUP BY arm;

-- E. Each person contributes one measurement per metric. For ratio metrics,
-- use the customer-level delta method. Example for AOV:
-- group AOV + (individual sales - group AOV * individual orders) / mean orders.
-- The average equals the group ratio. Its variance accounts for repeat orders.
CREATE TEMPORARY TABLE m4_values AS
SELECT p.arm,m.id,
 CASE m.id
   WHEN 1 THEN p.pre_orders
   WHEN 2 THEN p.pre_gmv
   WHEN 3 THEN p.age_days
   WHEN 4 THEN 100*(p.n>0)
   WHEN 5 THEN p.n
   WHEN 6 THEN r.aov+(p.sales-r.aov*p.n)/r.mean_n
   WHEN 7 THEN p.variable_cm
   WHEN 8 THEN p.full_cm
   WHEN 9 THEN r.cm_per_order+(p.full_cm-r.cm_per_order*p.n)/r.mean_n
   WHEN 10 THEN p.w1 WHEN 11 THEN p.w2 WHEN 12 THEN p.w3 WHEN 13 THEN p.w4
   WHEN 14 THEN p.w5 WHEN 15 THEN p.w6 WHEN 16 THEN p.w7 WHEN 17 THEN p.w8
   -- Paired change for each person, in orders per week.
   WHEN 18 THEN (p.w7+p.w8-p.w1-p.w2)/2.0
 END AS y
FROM m4_people p JOIN m4_rates r ON r.arm=p.arm
CROSS JOIN (
 SELECT 1 AS id UNION ALL SELECT 2 UNION ALL SELECT 3 UNION ALL SELECT 4
 UNION ALL SELECT 5 UNION ALL SELECT 6 UNION ALL SELECT 7 UNION ALL SELECT 8
 UNION ALL SELECT 9 UNION ALL SELECT 10 UNION ALL SELECT 11 UNION ALL SELECT 12
 UNION ALL SELECT 13 UNION ALL SELECT 14 UNION ALL SELECT 15 UNION ALL SELECT 16
 UNION ALL SELECT 17 UNION ALL SELECT 18
) m;

-- F. Independent groups, unequal variances. No order-level independent tests.
CREATE TEMPORARY TABLE m4_stats AS
SELECT id,arm,COUNT(y) AS users_n,AVG(y) AS estimate,VAR_SAMP(y) AS variance_y
FROM m4_values GROUP BY id,arm;

CREATE TEMPORARY TABLE m4_effects AS
WITH paired AS (
 SELECT id,MAX(IF(arm='control',estimate,NULL)) AS control_value,
        MAX(IF(arm='free_delivery',estimate,NULL)) AS free_value,
        SQRT(SUM(variance_y/users_n)) AS se,
        SQRT(AVG(variance_y)) AS pooled_sd
 FROM m4_stats GROUP BY id
)
SELECT id,control_value,free_value,free_value-control_value AS diff,
       (free_value-control_value)/NULLIF(se,0) AS z_score,
       (free_value-control_value)/NULLIF(pooled_sd,0) AS std_diff,
       free_value-control_value-1.95996398454*se AS low95,
       free_value-control_value+1.95996398454*se AS high95
FROM paired;

-- Result 4. Baseline balance. Standardized differences show practical size.
SELECT ELT(id,'Pre orders/user','Pre GMV/user INR','Account age in days') AS baseline_metric,
 ROUND(control_value,4) AS control_value,ROUND(free_value,4) AS free_value,
 ROUND(diff,4) AS free_minus_control,ROUND(std_diff,4) AS standardized_difference,
 ROUND(z_score,5) AS z_score,ROUND(low95,4) AS ci_low,ROUND(high95,4) AS ci_high
FROM m4_effects WHERE id<=3 ORDER BY id;

-- Result 5. Main effects. Conversion difference is in percentage points.
-- Large-sample, two-sided 5% test. A 95% interval excluding zero is significant.
-- Use z_score in Excel: =2*NORM.S.DIST(-ABS(A1),TRUE) if A1 contains z.
SELECT ELT(id-3,'Conversion (%)','Night orders/user','AOV (INR)',
 'Before store cost (INR/user)','Allocated margin (INR/user)','Allocated margin (INR/order)') AS metric,
 ROUND(control_value,6) AS control_value,ROUND(free_value,6) AS free_value,
 ROUND(diff,6) AS free_minus_control,ROUND(low95,6) AS ci_low,
 ROUND(high95,6) AS ci_high,ROUND(z_score,6) AS z_score,
 CASE WHEN z_score IS NULL THEN 'Undefined'
      WHEN low95>0 OR high95<0 THEN 'Yes' ELSE 'No' END AS significant_5pct
FROM m4_effects WHERE id BETWEEN 4 AND 9 ORDER BY id;

-- Result 6. Relative frequency lift. Work on a log scale to
-- calculate a positive ratio interval, then convert it back to percent.
-- This adds one result grid between the main effects and weekly results.
WITH ratio_calc AS (
 SELECT MAX(IF(arm='free_delivery',estimate,NULL))/
        MAX(IF(arm='control',estimate,NULL)) AS rate_ratio,
        SQRT(SUM(variance_y/(users_n*estimate*estimate))) AS log_se
 FROM m4_stats WHERE id=5
)
SELECT ROUND(100*(rate_ratio-1),2) AS frequency_lift_pct,
 ROUND(100*(rate_ratio*EXP(-1.95996398454*log_se)-1),2) AS lift_low95_pct,
 ROUND(100*(rate_ratio*EXP( 1.95996398454*log_se)-1),2) AS lift_high95_pct
FROM ratio_calc;

-- Result 7. Weekly pointwise intervals, descriptive. All assigned users remain.
SELECT id-9 AS week_no,ADDDATE(DATE('2026-09-28'),7*(id-10)) AS week_start,
 ROUND(control_value,6) AS control_orders_user,ROUND(free_value,6) AS free_orders_user,
 ROUND(diff,6) AS extra_orders_user,ROUND(100*diff/control_value,2) AS lift_pct,
 ROUND(low95,6) AS ci_low,ROUND(high95,6) AS ci_high
FROM m4_effects WHERE id BETWEEN 10 AND 17 ORDER BY id;

-- Result 8. Novelty: compare the average weekly gap in weeks 1-2 vs 7-8.
-- A negative change indicates a smaller treatment effect in the late weeks.
SELECT ROUND(AVG(IF(id IN (10,11),diff,NULL)),6) AS early_gap,
       ROUND(AVG(IF(id IN (16,17),diff,NULL)),6) AS late_gap,
       ROUND(MAX(IF(id=18,diff,NULL)),6) AS late_minus_early,
       ROUND(MAX(IF(id=18,low95,NULL)),6) AS ci_low,
       ROUND(MAX(IF(id=18,high95,NULL)),6) AS ci_high,
       ROUND(MAX(IF(id=18,z_score,NULL)),6) AS z_score
FROM m4_effects;

-- G. Sensitivity to baseline imbalance. Match group mixes by city and 90-day
-- account-age bands, weighting each cell by its share of all assigned users.
CREATE TEMPORARY TABLE m4_strata AS
SELECT city,FLOOR(age_days/90) AS age_band,COUNT(*) AS weight_n,
 AVG(IF(arm='free_delivery',n*1.0E0,NULL))-AVG(IF(arm='control',n*1.0E0,NULL)) AS order_gap,
 AVG(IF(arm='free_delivery',variable_cm*1.0E0,NULL))-
 AVG(IF(arm='control',variable_cm*1.0E0,NULL)) AS cm_gap
FROM m4_people GROUP BY city,FLOOR(age_days/90);

-- Result 9. Interpret only if every cell contains both groups.
SELECT COUNT(*) AS cells,SUM(order_gap IS NULL OR cm_gap IS NULL) AS unmatched_cells,
 ROUND(SUM(weight_n*order_gap)/SUM(weight_n),6) AS adjusted_order_gap,
 ROUND(SUM(weight_n*cm_gap)/SUM(weight_n),6) AS adjusted_before_store_gap
FROM m4_strata;

-- H. Data checks, not tests for business significance.
CREATE TEMPORARY TABLE m4_check (
 check_name VARCHAR(80), observed DECIMAL(22,6), expected DECIMAL(22,6)
);
INSERT INTO m4_check SELECT 'Distinct assignments',COUNT(DISTINCT customer_id),42000 FROM m4_people;
INSERT INTO m4_check SELECT 'Assignment rows',COUNT(*),42000 FROM m4_people;
INSERT INTO m4_check SELECT 'Wrong assignment date',COUNT(*),0 FROM raw_experiment_assignment
 WHERE assigned_at IS NULL OR assigned_at<>'2026-09-28';
INSERT INTO m4_check SELECT 'Missing or invalid baseline',COUNT(*),0 FROM m4_people
 WHERE city IS NULL OR age_days IS NULL OR age_days<0 OR arm IS NULL OR arm NOT IN ('control','free_delivery');
INSERT INTO m4_check SELECT 'Free delivery users',COUNT(*),21098 FROM m4_people WHERE arm='free_delivery';
INSERT INTO m4_check SELECT 'Control orders',SUM(n),13589 FROM m4_people WHERE arm='control';
INSERT INTO m4_check SELECT 'Free delivery orders',SUM(n),15754 FROM m4_people WHERE arm='free_delivery';
INSERT INTO m4_check SELECT 'Distinct delivered night orders',COUNT(DISTINCT order_id),29343 FROM m4_nights;
INSERT INTO m4_check SELECT 'Fee or assignment mismatches',COUNT(*),0 FROM m4_nights o
 LEFT JOIN raw_experiment_assignment a ON a.customer_id=o.customer_id
 WHERE a.customer_id IS NULL OR o.delivery_fee IS NULL
 OR o.delivery_fee<>IF(a.experiment_group='control',25,0);
INSERT INTO m4_check SELECT 'Users with inconsistent weekly counts',COUNT(*),0 FROM m4_people
 WHERE n<>w1+w2+w3+w4+w5+w6+w7+w8;
INSERT INTO m4_check SELECT 'Night buyers',SUM(n>0),8968 FROM m4_people;
INSERT INTO m4_check SELECT 'M2 allocated margin INR',ROUND(SUM(full_cm),2),-631513.43 FROM m4_people;
INSERT INTO m4_check SELECT 'M3 frequency lift pct',ROUND(100*diff/control_value,2),14.85 FROM m4_effects WHERE id=5;
INSERT INTO m4_check SELECT 'Metrics with complete intervals',COUNT(*),18 FROM m4_effects WHERE low95 IS NOT NULL AND high95>=low95;
INSERT INTO m4_check SELECT 'Unmatched adjustment cells',COUNT(*),0 FROM m4_strata WHERE order_gap IS NULL OR cm_gap IS NULL;
-- Result 10. Any CHECK means the input or output needs review.
SELECT check_name,observed,expected,IF(observed=expected,'PASS','CHECK') AS result
FROM m4_check ORDER BY check_name;
