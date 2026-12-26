-- Zippto Night Owl | Bonus 1 | MySQL 8
-- Run the entire file after M1. Read-only. No M2, M3 or M4 tables required.
-- M1 already removed duplicate events and converted timestamps to IST.
-- Read m1_events directly. Refund amounts are irrelevant to order counts.
USE zippto_v11;

-- 1. Check the input. Expected values in order: 42000, 42000, 143255, 144383, 29343.
SELECT (SELECT COUNT(*) FROM raw_experiment_assignment) AS assigned_rows,
       (SELECT COUNT(DISTINCT customer_id) FROM raw_experiment_assignment) AS unique_people,
       SUM(CASE WHEN placed_ist < '2026-09-28' AND HOUR(placed_ist)>=4 THEN 1 ELSE 0 END) AS day_before,
       SUM(CASE WHEN placed_ist >= '2026-09-28' AND HOUR(placed_ist)>=4 THEN 1 ELSE 0 END) AS day_after,
       SUM(CASE WHEN placed_ist >= '2026-09-28' AND HOUR(placed_ist)<4 THEN 1 ELSE 0 END) AS night_after
FROM m1_events
WHERE is_test='False' AND status='DELIVERED'
  AND placed_ist >= '2026-08-03' AND placed_ist < '2026-11-23';

-- 2. Three comparisons, each with a first group and a comparison group.
-- Aggregate before joining. At most one count row per buyer reaches the join.
WITH counts_by_buyer AS (
 SELECT customer_id,
   SUM(CASE WHEN placed_ist < '2026-09-28' AND HOUR(placed_ist)>=4 THEN 1 ELSE 0 END) AS pre_n,
   SUM(CASE WHEN placed_ist >= '2026-09-28' AND HOUR(placed_ist)>=4 THEN 1 ELSE 0 END) AS post_n,
   SUM(CASE WHEN placed_ist >= '2026-09-28' AND HOUR(placed_ist)<4 THEN 1 ELSE 0 END) AS night_n
 FROM m1_events
 WHERE is_test='False' AND status='DELIVERED'
   AND placed_ist >= '2026-08-03' AND placed_ist < '2026-11-23'
 GROUP BY customer_id
), people AS (
 -- Include assigned customers with zero deliveries.
 SELECT a.customer_id, a.experiment_group, COALESCE(c.pre_n,0) AS pre_n,
        COALESCE(c.post_n,0) AS post_n, COALESCE(c.night_n,0) AS night_n
 FROM raw_experiment_assignment a
 LEFT JOIN counts_by_buyer c ON c.customer_id=a.customer_id
), samples AS (
 SELECT 1 AS test_id, 'All assigned customers' AS population,
   CASE WHEN night_n>0 THEN 1 ELSE 0 END AS first_group, pre_n,post_n,night_n FROM people
 UNION ALL
 SELECT 2, 'Active after launch', CASE WHEN night_n>0 THEN 1 ELSE 0 END,pre_n,post_n,night_n
 FROM people WHERE post_n+night_n>0
 UNION ALL
 SELECT 3, 'Randomized fee test', CASE WHEN experiment_group='free_delivery' THEN 1 ELSE 0 END,
   pre_n,post_n,night_n FROM people
), totals AS (
 SELECT test_id,population,first_group, COUNT(*) AS n,
   SUM(pre_n) AS day_before, SUM(post_n) AS day_after, SUM(night_n) AS night_after,
   AVG(pre_n*1.00000000) AS before_avg, AVG(post_n*1.00000000) AS after_avg,
   AVG((post_n-pre_n)*1.00000000) AS change_avg,
   SUM(1.0*post_n*post_n) AS post_squares,
   SUM(1.0*(post_n-pre_n)*(post_n-pre_n)) AS change_squares
 FROM samples GROUP BY test_id,population,first_group
), stats AS (
 -- Estimated variance of a mean = sample variance divided by group size.
 SELECT t.*,
   (post_squares - n*after_avg*after_avg)/(n*(n-1)) AS v_post,
   (change_squares - n*change_avg*change_avg)/(n*(n-1)) AS v_change
 FROM totals t
)
-- Each comparison appears once. Gaps always mean first group minus comparison group.
-- Approximate 95% intervals use independent customers and a normal approximation.
SELECT f.population,
 CASE WHEN f.test_id=3 THEN 'Free delivery' ELSE 'Night users' END AS first_group_name,
 CASE WHEN f.test_id=3 THEN 'Control' WHEN f.test_id=2 THEN 'Day only' ELSE 'No night orders' END AS other_group_name,
 f.n AS first_people, b.n AS other_people,
 f.day_before AS first_day_before,b.day_before AS other_day_before,
 f.day_after AS first_day_after,b.day_after AS other_day_after,
 f.night_after AS first_nights,b.night_after AS other_nights,
 ROUND(f.before_avg,4) AS first_before_avg,ROUND(b.before_avg,4) AS other_before_avg,
 ROUND(f.after_avg,4) AS first_after_avg,ROUND(b.after_avg,4) AS other_after_avg,
 ROUND(f.after_avg-b.after_avg,4) AS after_gap,
 ROUND(f.after_avg-b.after_avg-1.96*SQRT(f.v_post+b.v_post),4) AS after_low95,
 ROUND(f.after_avg-b.after_avg+1.96*SQRT(f.v_post+b.v_post),4) AS after_high95,
 ROUND(f.change_avg,4) AS first_change, ROUND(b.change_avg,4) AS other_change,
 ROUND(f.change_avg-b.change_avg,4) AS change_gap,
 ROUND(f.change_avg-b.change_avg-1.96*SQRT(f.v_change+b.v_change),4) AS change_low95,
 ROUND(f.change_avg-b.change_avg+1.96*SQRT(f.v_change+b.v_change),4) AS change_high95
FROM stats f JOIN stats b ON b.test_id=f.test_id AND b.first_group=0
WHERE f.first_group=1 ORDER BY f.test_id;
