-- Zippto Night Owl | Bonus 2 | MySQL 8 | Run the whole script after M1.
-- Only session-specific temporary tables are created. No permanent data changes.
-- Night demand = delivered orders placed at 00:00 to 03:59 IST across all cities.
USE zippto_v11;
DROP TEMPORARY TABLE IF EXISTS b2_errors;
DROP TEMPORARY TABLE IF EXISTS b2_days;

-- A. Read the deduplicated M1 events once. Every night has deliveries in v1.1.
CREATE TEMPORARY TABLE b2_days AS
SELECT DATE(placed_ist) AS night_date, WEEKDAY(placed_ist) AS dow,
       COUNT(*) AS orders_n
FROM m1_events
WHERE is_test='False' AND status='DELIVERED'
  AND placed_ist >= '2026-09-28' AND placed_ist < '2026-11-23'
  AND HOUR(placed_ist)<4
GROUP BY DATE(placed_ist), WEEKDAY(placed_ist);

-- Result 1. Stop if these differ from 56, 29343, 2026-09-28, 2026-11-22.
SELECT COUNT(*) AS nights, SUM(orders_n) AS night_orders,
       MIN(night_date) AS first_night, MAX(night_date) AS last_night
FROM b2_days;

-- B. Predict all 28 test nights from one cutoff, without using later outcomes.
-- Model A holds the most recent seven-night average fixed.
-- Model B uses the average of the four matching weekdays before the cutoff.
CREATE TEMPORARY TABLE b2_errors AS
SELECT night_date,orders_n, last_seven, same_weekday,
       ABS(orders_n-last_seven) AS err7, ABS(orders_n-same_weekday) AS err_dow
FROM (
 SELECT night_date,orders_n,
   AVG(CASE WHEN night_date >= '2026-10-19' AND night_date < '2026-10-26'
            THEN orders_n*1.00000000 END) OVER () AS last_seven,
   AVG(CASE WHEN night_date < '2026-10-26' THEN orders_n*1.00000000 END)
     OVER (PARTITION BY dow) AS same_weekday
 FROM b2_days
) AS predictions
WHERE night_date >= '2026-10-26';

-- Result 2. MAE = mean absolute error in orders per night. Lower wins.
SELECT COUNT(*) AS test_nights, SUM(orders_n) AS test_orders,
       ROUND(AVG(err7),2) AS last7_mae, ROUND(AVG(err_dow),2) AS weekday_mae,
       ROUND(100*SUM(err7)/SUM(orders_n),2) AS last7_wape_pct,
       ROUND(100*SUM(err_dow)/SUM(orders_n),2) AS weekday_wape_pct,
       CASE WHEN AVG(err7)<=AVG(err_dow) THEN 'Last 7 nights' ELSE 'Same weekday' END AS winner
FROM b2_errors;

-- C. Refit the winning method using data available on Nov 22.
-- Shift the last 28 dates by 28 days to generate exactly four future weeks.
-- Keep fractional expectations until after summing. The window calculations
-- use all 56 dates before the outer filter selects 28 dates.
-- Result 3. The final two columns are repeated totals. Do not add them.
WITH fitted AS (
 SELECT night_date,
   AVG(CASE WHEN night_date >= '2026-11-16' THEN orders_n*1.00000000 END)
     OVER () AS recent_mean,
   AVG(orders_n*1.00000000) OVER (PARTITION BY dow) AS weekday_mean
 FROM b2_days
), choice AS (
 SELECT AVG(err7) AS mae7, AVG(err_dow) AS mae_dow FROM b2_errors
), forecast AS (
 SELECT DATE_ADD(night_date, INTERVAL 28 DAY) AS forecast_date,
        1 + FLOOR(DATEDIFF(night_date,'2026-10-26')/7) AS week_no,
        CASE WHEN mae7<=mae_dow THEN recent_mean ELSE weekday_mean END AS prediction
 FROM fitted CROSS JOIN choice
 WHERE night_date >= '2026-10-26'
)
SELECT forecast_date, week_no, ROUND(prediction,2) AS expected_orders,
       ROUND(SUM(prediction) OVER (PARTITION BY week_no),0) AS week_total,
       ROUND(SUM(prediction) OVER (),0) AS four_week_total
FROM forecast ORDER BY forecast_date;

-- Result 4. Historical weekly totals for a simple planning range.
-- Min and max of weeks 5 to 8 describe recent variation, not confidence limits.
SELECT MIN(night_date) AS week_start, MAX(night_date) AS week_end,
       SUM(orders_n) AS actual_orders
FROM b2_days GROUP BY FLOOR(DATEDIFF(night_date,'2026-09-28')/7)
ORDER BY week_start;
DROP TEMPORARY TABLE b2_errors;
DROP TEMPORARY TABLE b2_days;
