-- FreshRetailNet demand and stockout analysis
-- Stockout exposure: stock_hour6_22_cnt > 0
-- sale_amount is globally normalized demand
\set ON_ERROR_STOP on

CREATE TABLE IF NOT EXISTS freshretail_daily (
    split TEXT NOT NULL,
    city_id INTEGER NOT NULL,
    store_id INTEGER NOT NULL,
    management_group_id INTEGER NOT NULL,
    first_category_id INTEGER NOT NULL,
    second_category_id INTEGER NOT NULL,
    third_category_id INTEGER NOT NULL,
    product_id INTEGER NOT NULL,
    dt DATE NOT NULL,
    sale_amount NUMERIC,
    stock_hour6_22_cnt INTEGER,
    discount NUMERIC,
    holiday_flag INTEGER,
    activity_flag INTEGER,
    precpt NUMERIC,
    avg_temperature NUMERIC,
    avg_humidity NUMERIC,
    avg_wind_level NUMERIC,
    PRIMARY KEY (split, city_id, store_id, management_group_id,
                first_category_id, second_category_id,
                third_category_id, product_id, dt)
);

CREATE INDEX IF NOT EXISTS idx_fresh_store_product
    ON freshretail_daily(store_id, product_id);
CREATE INDEX IF NOT EXISTS idx_fresh_dt ON freshretail_daily(dt);
CREATE INDEX IF NOT EXISTS idx_fresh_category
    ON freshretail_daily(first_category_id, second_category_id, third_category_id);

-- Data quality and grain checks
SELECT split, COUNT(*) AS row_count,
       COUNT(DISTINCT (store_id, product_id, dt)) AS distinct_store_product_dates
FROM freshretail_daily
GROUP BY split
ORDER BY split;

SELECT
    COUNT(*) AS duplicate_store_product_date_rows
FROM (
    SELECT split, store_id, product_id, dt
    FROM freshretail_daily
    GROUP BY split, store_id, product_id, dt
    HAVING COUNT(*) > 1
) duplicate_grain;

-- Store-product-date grain
DROP TABLE IF EXISTS fresh_store_product_day CASCADE;
CREATE TABLE fresh_store_product_day AS
SELECT
    split,
    city_id,
    store_id,
    management_group_id,
    first_category_id,
    second_category_id,
    third_category_id,
    product_id,
    dt,
    SUM(sale_amount) AS normalized_sales,
    MAX(CASE WHEN stock_hour6_22_cnt > 0 THEN 1 ELSE 0 END) AS stockout_exposed,
    MAX(stock_hour6_22_cnt) AS stockout_hours,
    AVG(discount) AS discount,
    MAX(holiday_flag) AS holiday_flag,
    MAX(activity_flag) AS activity_flag
FROM freshretail_daily
GROUP BY split, city_id, store_id, management_group_id,
         first_category_id, second_category_id, third_category_id,
         product_id, dt;

-- Store-product metrics
DROP TABLE IF EXISTS fresh_store_product_metrics CASCADE;
CREATE TABLE fresh_store_product_metrics AS
SELECT
    split,
    store_id,
    product_id,
    first_category_id,
    COUNT(*) AS observed_days,
    AVG(normalized_sales) AS average_normalized_demand,
    STDDEV_SAMP(normalized_sales) AS demand_stddev,
    CASE WHEN AVG(normalized_sales) > 0
         THEN STDDEV_SAMP(normalized_sales) / AVG(normalized_sales)
         ELSE NULL END AS coefficient_of_variation,
    SUM(stockout_exposed) AS stockout_days,
    100.0 * SUM(stockout_exposed) / COUNT(*) AS stockout_day_pct,
    AVG(stockout_hours) AS average_stockout_hours
FROM fresh_store_product_day
GROUP BY split, store_id, product_id, first_category_id;

-- Observed distribution thresholds
DROP TABLE IF EXISTS fresh_thresholds CASCADE;
CREATE TABLE fresh_thresholds AS
SELECT
    PERCENTILE_CONT(0.75) WITHIN GROUP (ORDER BY average_normalized_demand)
        AS high_demand_p75,
    PERCENTILE_CONT(0.75) WITHIN GROUP (ORDER BY stockout_day_pct)
        AS high_stockout_p75,
    PERCENTILE_CONT(0.75) WITHIN GROUP (ORDER BY coefficient_of_variation)
        FILTER (WHERE coefficient_of_variation IS NOT NULL) AS high_variability_p75
FROM fresh_store_product_metrics
WHERE split = 'train';

DROP TABLE IF EXISTS fresh_priority CASCADE;
CREATE TABLE fresh_priority AS
SELECT spm.*,
    CASE
        WHEN spm.stockout_days >= 7
          AND spm.average_normalized_demand >= ft.high_demand_p75
          AND spm.coefficient_of_variation >= ft.high_variability_p75
          THEN 'High monitoring priority'
        WHEN spm.stockout_days >= 7
          AND (spm.average_normalized_demand >= ft.high_demand_p75
               OR spm.stockout_day_pct >= ft.high_stockout_p75)
          THEN 'Moderate monitoring priority'
        ELSE 'Standard monitoring'
    END AS monitoring_priority
FROM fresh_store_product_metrics spm
CROSS JOIN fresh_thresholds ft
WHERE spm.split = 'train';

-- 1. Products with highest average normalized demand
SELECT product_id, AVG(normalized_sales) AS average_normalized_demand,
       COUNT(*) AS observed_rows
FROM fresh_store_product_day
WHERE split = 'train'
GROUP BY product_id
HAVING COUNT(*) >= 30
ORDER BY average_normalized_demand DESC LIMIT 20;

-- 2. Products with highest stockout exposure
SELECT product_id,
       100.0 * SUM(stockout_exposed) / COUNT(*) AS stockout_day_pct,
       SUM(stockout_exposed) AS stockout_days,
       COUNT(*) AS observed_days
FROM fresh_store_product_day
WHERE split = 'train'
GROUP BY product_id
HAVING COUNT(*) >= 30
ORDER BY stockout_day_pct DESC, stockout_days DESC LIMIT 20;

-- 3. Stores with highest stockout-day percentages
SELECT store_id,
       100.0 * SUM(stockout_exposed) / COUNT(*) AS stockout_day_pct,
       SUM(stockout_exposed) AS stockout_days,
       COUNT(*) AS observed_store_product_days
FROM fresh_store_product_day
WHERE split = 'train'
GROUP BY store_id
HAVING COUNT(*) >= 30
ORDER BY stockout_day_pct DESC LIMIT 20;

-- 4. Store-product combinations with repeated stockouts
SELECT store_id, product_id, observed_days, stockout_days,
       ROUND(stockout_day_pct::NUMERIC, 2) AS stockout_day_pct,
       ROUND(average_normalized_demand::NUMERIC, 4) AS average_normalized_demand
FROM fresh_priority
WHERE stockout_days >= 7
ORDER BY stockout_day_pct DESC, average_normalized_demand DESC LIMIT 30;

-- 5. Weekday versus weekend normalized demand
SELECT CASE WHEN EXTRACT(ISODOW FROM dt) IN (6,7)
            THEN 'Weekend' ELSE 'Weekday' END AS day_type,
       AVG(normalized_sales) AS average_normalized_demand,
       COUNT(*) AS observed_store_product_days
FROM fresh_store_product_day
WHERE split = 'train'
GROUP BY CASE WHEN EXTRACT(ISODOW FROM dt) IN (6,7)
              THEN 'Weekend' ELSE 'Weekday' END;

-- 6. Demand variation across first-level categories
SELECT first_category_id,
       AVG(normalized_sales) AS average_normalized_demand,
       STDDEV_SAMP(normalized_sales) AS demand_stddev,
       COUNT(*) AS observed_store_product_days
FROM fresh_store_product_day
WHERE split = 'train'
GROUP BY first_category_id
HAVING COUNT(*) >= 30
ORDER BY average_normalized_demand DESC;

-- 7. Discount and normalized demand relationship
SELECT
    CASE WHEN discount >= 1.0 THEN 'No discount'
         WHEN discount >= 0.9 THEN 'Discount 0-10%'
         WHEN discount >= 0.8 THEN 'Discount 10-20%'
         ELSE 'Discount over 20%' END AS discount_band,
    AVG(normalized_sales) AS average_normalized_demand,
    COUNT(*) AS observed_store_product_days
FROM fresh_store_product_day
WHERE split = 'train'
GROUP BY CASE WHEN discount >= 1.0 THEN 'No discount'
              WHEN discount >= 0.9 THEN 'Discount 0-10%'
              WHEN discount >= 0.8 THEN 'Discount 10-20%'
              ELSE 'Discount over 20%' END
ORDER BY average_normalized_demand DESC;

-- 8. Holiday and activity periods versus normal demand
SELECT holiday_flag, activity_flag,
       AVG(normalized_sales) AS average_normalized_demand,
       COUNT(*) AS observed_store_product_days
FROM fresh_store_product_day
WHERE split = 'train'
GROUP BY holiday_flag, activity_flag
ORDER BY average_normalized_demand DESC;

-- 9. Most unusually variable products
SELECT store_id, product_id, observed_days,
       ROUND(average_normalized_demand::NUMERIC, 4) AS average_normalized_demand,
       ROUND(demand_stddev::NUMERIC, 4) AS demand_stddev,
       ROUND(coefficient_of_variation::NUMERIC, 4) AS coefficient_of_variation
FROM fresh_store_product_metrics
WHERE split = 'train'
  AND observed_days >= 30
  AND average_normalized_demand > 0
  AND coefficient_of_variation IS NOT NULL
ORDER BY coefficient_of_variation DESC LIMIT 20;

-- 10. Store-product combinations to monitor
SELECT store_id, product_id, observed_days, stockout_days,
       ROUND(stockout_day_pct::NUMERIC, 2) AS stockout_day_pct,
       ROUND(average_normalized_demand::NUMERIC, 4) AS average_normalized_demand,
       ROUND(coefficient_of_variation::NUMERIC, 4) AS coefficient_of_variation,
       monitoring_priority
FROM fresh_priority
WHERE monitoring_priority IN ('High monitoring priority',
                              'Moderate monitoring priority')
ORDER BY CASE monitoring_priority
              WHEN 'High monitoring priority' THEN 1
              ELSE 2 END,
         stockout_day_pct DESC LIMIT 50;

-- 11. Stockout exposure over time
SELECT dt,
       COUNT(*) AS observed_store_product_days,
       SUM(stockout_exposed) AS stockout_store_product_days,
       100.0 * SUM(stockout_exposed) / COUNT(*) AS stockout_day_pct
FROM fresh_store_product_day
WHERE split = 'train'
GROUP BY dt
ORDER BY dt;

-- 12. Relationship between product demand and stockout exposure
WITH product_stats AS (
    SELECT product_id,
           AVG(normalized_sales) AS average_normalized_demand,
           100.0 * SUM(stockout_exposed) / COUNT(*) AS stockout_day_pct
    FROM fresh_store_product_day
    WHERE split = 'train'
    GROUP BY product_id
)
SELECT CORR(average_normalized_demand, stockout_day_pct)
           AS pearson_correlation,
       COUNT(*) AS product_count
FROM product_stats;
