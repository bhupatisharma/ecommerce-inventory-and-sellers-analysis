-- Olist seller reliability analysis
\set ON_ERROR_STOP on

DROP TABLE IF EXISTS olist_order_reviews CASCADE;
DROP TABLE IF EXISTS olist_order_payments CASCADE;
DROP TABLE IF EXISTS olist_order_items CASCADE;
DROP TABLE IF EXISTS olist_product_category_translation CASCADE;
DROP TABLE IF EXISTS olist_products CASCADE;
DROP TABLE IF EXISTS olist_sellers CASCADE;
DROP TABLE IF EXISTS olist_orders CASCADE;
DROP TABLE IF EXISTS olist_customers CASCADE;
DROP TABLE IF EXISTS olist_geolocation CASCADE;

CREATE TABLE olist_customers (
    customer_id TEXT PRIMARY KEY,
    customer_unique_id TEXT NOT NULL,
    customer_zip_code_prefix TEXT NOT NULL,
    customer_city TEXT NOT NULL,
    customer_state CHAR(2) NOT NULL
);

CREATE TABLE olist_orders (
    order_id TEXT PRIMARY KEY,
    customer_id TEXT NOT NULL REFERENCES olist_customers(customer_id),
    order_status TEXT NOT NULL,
    order_purchase_timestamp TIMESTAMP,
    order_approved_at TIMESTAMP,
    order_delivered_carrier_date TIMESTAMP,
    order_delivered_customer_date TIMESTAMP,
    order_estimated_delivery_date TIMESTAMP
);

CREATE TABLE olist_sellers (
    seller_id TEXT PRIMARY KEY,
    seller_zip_code_prefix TEXT NOT NULL,
    seller_city TEXT NOT NULL,
    seller_state CHAR(2) NOT NULL
);

CREATE TABLE olist_products (
    product_id TEXT PRIMARY KEY,
    product_category_name TEXT,
    product_name_length INTEGER,
    product_description_length INTEGER,
    product_photos_qty INTEGER,
    product_weight_g INTEGER,
    product_length_cm INTEGER,
    product_height_cm INTEGER,
    product_width_cm INTEGER
);

CREATE TABLE olist_product_category_translation (
    product_category_name TEXT PRIMARY KEY,
    product_category_name_english TEXT NOT NULL
);

CREATE TABLE olist_order_items (
    order_id TEXT NOT NULL REFERENCES olist_orders(order_id),
    order_item_id INTEGER NOT NULL,
    product_id TEXT NOT NULL REFERENCES olist_products(product_id),
    seller_id TEXT NOT NULL REFERENCES olist_sellers(seller_id),
    shipping_limit_date TIMESTAMP,
    price NUMERIC(12,2),
    freight_value NUMERIC(12,2),
    PRIMARY KEY (order_id, order_item_id)
);

CREATE TABLE olist_order_payments (
    order_id TEXT NOT NULL REFERENCES olist_orders(order_id),
    payment_sequential INTEGER NOT NULL,
    payment_type TEXT,
    payment_installments INTEGER,
    payment_value NUMERIC(12,2),
    PRIMARY KEY (order_id, payment_sequential)
);

CREATE TABLE olist_order_reviews (
    review_id TEXT,
    order_id TEXT NOT NULL REFERENCES olist_orders(order_id),
    review_score INTEGER,
    review_comment_title TEXT,
    review_comment_message TEXT,
    review_creation_date TIMESTAMP,
    review_answer_timestamp TIMESTAMP
);

CREATE TABLE olist_geolocation (
    geolocation_zip_code_prefix TEXT NOT NULL,
    geolocation_lat NUMERIC(10,6),
    geolocation_lng NUMERIC(10,6),
    geolocation_city TEXT,
    geolocation_state CHAR(2)
);

\copy olist_customers FROM 'data/olist_customers_dataset.csv' WITH (FORMAT csv, HEADER true)
\copy olist_orders FROM 'data/olist_orders_dataset.csv' WITH (FORMAT csv, HEADER true)
\copy olist_sellers FROM 'data/olist_sellers_dataset.csv' WITH (FORMAT csv, HEADER true)
\copy olist_product_category_translation FROM 'data/product_category_name_translation.csv' WITH (FORMAT csv, HEADER true)
\copy olist_products FROM 'data/olist_products_dataset.csv' WITH (FORMAT csv, HEADER true)
\copy olist_order_items FROM 'data/olist_order_items_dataset.csv' WITH (FORMAT csv, HEADER true)
\copy olist_order_payments FROM 'data/olist_order_payments_dataset.csv' WITH (FORMAT csv, HEADER true)
\copy olist_order_reviews FROM 'data/olist_order_reviews_dataset.csv' WITH (FORMAT csv, HEADER true)
\copy olist_geolocation FROM 'data/olist_geolocation_dataset.csv' WITH (FORMAT csv, HEADER true)

CREATE INDEX idx_orders_status ON olist_orders(order_status);
CREATE INDEX idx_orders_purchase_timestamp ON olist_orders(order_purchase_timestamp);
CREATE INDEX idx_order_items_order_id ON olist_order_items(order_id);
CREATE INDEX idx_order_items_seller_id ON olist_order_items(seller_id);
CREATE INDEX idx_order_items_product_id ON olist_order_items(product_id);
CREATE INDEX idx_reviews_order_id ON olist_order_reviews(order_id);

-- Imported row counts
SELECT 'customers' AS table_name, COUNT(*) AS row_count FROM olist_customers
UNION ALL SELECT 'orders', COUNT(*) FROM olist_orders
UNION ALL SELECT 'order_items', COUNT(*) FROM olist_order_items
UNION ALL SELECT 'order_payments', COUNT(*) FROM olist_order_payments
UNION ALL SELECT 'order_reviews', COUNT(*) FROM olist_order_reviews
UNION ALL SELECT 'products', COUNT(*) FROM olist_products
UNION ALL SELECT 'sellers', COUNT(*) FROM olist_sellers
UNION ALL SELECT 'category_translation', COUNT(*) FROM olist_product_category_translation
UNION ALL SELECT 'geolocation', COUNT(*) FROM olist_geolocation;

-- Missing delivery timestamps by order status
SELECT
    order_status,
    COUNT(*) AS order_count,
    COUNT(*) FILTER (WHERE order_delivered_customer_date IS NULL) AS missing_actual_delivery_count,
    COUNT(*) FILTER (
        WHERE order_status = 'delivered'
          AND order_delivered_customer_date IS NULL
    ) AS delivered_missing_actual_count
FROM olist_orders
GROUP BY order_status
ORDER BY order_count DESC;

-- One review score per order
CREATE TEMP TABLE order_review_score AS
SELECT order_id, AVG(review_score::NUMERIC) AS average_review_score
FROM olist_order_reviews
WHERE review_score BETWEEN 1 AND 5
GROUP BY order_id;

-- Distinct seller-order grain
CREATE TEMP TABLE seller_order AS
SELECT DISTINCT seller_id, order_id
FROM olist_order_items;

CREATE TEMP TABLE seller_metrics AS
WITH base AS (
    SELECT so.seller_id, so.order_id, o.order_status,
           o.order_delivered_customer_date, o.order_estimated_delivery_date,
           r.average_review_score
    FROM seller_order so
    JOIN olist_orders o ON o.order_id = so.order_id
    LEFT JOIN order_review_score r ON r.order_id = so.order_id
),
metrics AS (
    SELECT seller_id,
        COUNT(DISTINCT order_id) AS total_orders,
        COUNT(DISTINCT order_id) FILTER (WHERE order_status = 'delivered') AS delivered_orders,
        COUNT(DISTINCT order_id) FILTER (
            WHERE order_status = 'delivered'
              AND order_delivered_customer_date IS NOT NULL
              AND order_estimated_delivery_date IS NOT NULL
        ) AS eligible_delivered_orders,
        COUNT(DISTINCT order_id) FILTER (
            WHERE order_status = 'delivered'
              AND order_delivered_customer_date IS NOT NULL
              AND order_estimated_delivery_date IS NOT NULL
              AND order_delivered_customer_date > order_estimated_delivery_date
        ) AS late_delivered_orders,
        AVG(EXTRACT(EPOCH FROM (order_delivered_customer_date -
                                order_estimated_delivery_date)) / 86400.0)
            FILTER (
                WHERE order_status = 'delivered'
                  AND order_delivered_customer_date IS NOT NULL
                  AND order_estimated_delivery_date IS NOT NULL
            ) AS average_delivery_delay_days,
        COUNT(DISTINCT order_id) FILTER (WHERE order_status = 'canceled') AS canceled_orders,
        AVG(average_review_score) AS average_review_score
    FROM base
    GROUP BY seller_id
)
SELECT *,
    CASE WHEN eligible_delivered_orders > 0
         THEN 100.0 * late_delivered_orders / eligible_delivered_orders
         ELSE NULL END AS late_delivery_rate_pct,
    100.0 * canceled_orders / NULLIF(total_orders, 0) AS cancellation_rate_pct
FROM metrics;

CREATE TEMP TABLE seller_thresholds AS
SELECT
    PERCENTILE_CONT(0.75) WITHIN GROUP (ORDER BY late_delivery_rate_pct)
        FILTER (WHERE eligible_delivered_orders >= 30) AS late_p75,
    PERCENTILE_CONT(0.50) WITHIN GROUP (ORDER BY late_delivery_rate_pct)
        FILTER (WHERE eligible_delivered_orders >= 30) AS late_p50,
    PERCENTILE_CONT(0.75) WITHIN GROUP (ORDER BY cancellation_rate_pct)
        FILTER (WHERE total_orders >= 30) AS cancellation_p75,
    PERCENTILE_CONT(0.50) WITHIN GROUP (ORDER BY cancellation_rate_pct)
        FILTER (WHERE total_orders >= 30) AS cancellation_p50,
    PERCENTILE_CONT(0.25) WITHIN GROUP (ORDER BY average_review_score)
        FILTER (WHERE average_review_score IS NOT NULL) AS review_p25,
    PERCENTILE_CONT(0.50) WITHIN GROUP (ORDER BY total_orders) AS volume_median
FROM seller_metrics;

CREATE TEMP TABLE seller_segmented AS
SELECT sm.*,
    CASE
        WHEN sm.total_orders < 30 THEN 'Limited evidence'
        WHEN sm.late_delivery_rate_pct >= st.late_p75
          OR sm.cancellation_rate_pct >= st.cancellation_p75
          OR sm.average_review_score <= st.review_p25
          THEN 'Further investigation'
        WHEN sm.late_delivery_rate_pct <= st.late_p50
          AND sm.cancellation_rate_pct <= st.cancellation_p50
          AND sm.average_review_score >= st.review_p25
          THEN 'Analytical reliable segment'
        ELSE 'Analytical mixed segment'
    END AS reliability_segment
FROM seller_metrics sm
CROSS JOIN seller_thresholds st;

-- 1. Highest distinct order volume
SELECT seller_id, total_orders, delivered_orders
FROM seller_segmented ORDER BY total_orders DESC, seller_id LIMIT 20;

-- 2. Highest late delivery rates, minimum 30 eligible deliveries
SELECT seller_id, eligible_delivered_orders, late_delivered_orders,
       ROUND(late_delivery_rate_pct::NUMERIC, 2) AS late_delivery_rate_pct
FROM seller_segmented
WHERE eligible_delivered_orders >= 30
ORDER BY late_delivery_rate_pct DESC, eligible_delivered_orders DESC LIMIT 20;

-- 3. Highest cancellation rates, minimum 30 handled orders
SELECT seller_id, total_orders, canceled_orders,
       ROUND(cancellation_rate_pct::NUMERIC, 2) AS cancellation_rate_pct
FROM seller_segmented
WHERE total_orders >= 30
ORDER BY cancellation_rate_pct DESC, total_orders DESC LIMIT 20;

-- 4. Best and worst average review scores
(SELECT 'Best' AS ranking, seller_id, total_orders, average_review_score
 FROM seller_segmented
 WHERE total_orders >= 30 AND average_review_score IS NOT NULL
 ORDER BY average_review_score DESC, total_orders DESC LIMIT 10)
UNION ALL
(SELECT 'Worst' AS ranking, seller_id, total_orders, average_review_score
 FROM seller_segmented
 WHERE total_orders >= 30 AND average_review_score IS NOT NULL
 ORDER BY average_review_score ASC, total_orders DESC LIMIT 10);

-- 5. Consistently poor delivery performance
SELECT seller_id, eligible_delivered_orders, late_delivered_orders,
       ROUND(average_delivery_delay_days::NUMERIC, 2) AS average_delivery_delay_days,
       ROUND(late_delivery_rate_pct::NUMERIC, 2) AS late_delivery_rate_pct
FROM seller_segmented
WHERE eligible_delivered_orders >= 30
  AND late_delivery_rate_pct >= (SELECT late_p75 FROM seller_thresholds)
ORDER BY late_delivery_rate_pct DESC, eligible_delivered_orders DESC;

-- 6. Seller delivery delay versus review score correlation
SELECT CORR(average_delivery_delay_days, average_review_score) AS pearson_correlation,
       COUNT(*) FILTER (
           WHERE eligible_delivered_orders >= 30
             AND average_review_score IS NOT NULL
       ) AS eligible_seller_count
FROM seller_segmented;

-- 7. Category-level seller delivery problems
WITH category_orders AS (
    SELECT DISTINCT oi.order_id,
           COALESCE(t.product_category_name_english, 'Unknown category') AS category_name
    FROM olist_order_items oi
    JOIN olist_products p ON p.product_id = oi.product_id
    LEFT JOIN olist_product_category_translation t
      ON t.product_category_name = p.product_category_name
)
SELECT co.category_name,
       COUNT(DISTINCT co.order_id) AS distinct_orders,
       100.0 * COUNT(DISTINCT co.order_id) FILTER (
           WHERE o.order_status = 'delivered'
             AND o.order_delivered_customer_date IS NOT NULL
             AND o.order_estimated_delivery_date IS NOT NULL
             AND o.order_delivered_customer_date > o.order_estimated_delivery_date
       ) / NULLIF(COUNT(DISTINCT co.order_id) FILTER (
           WHERE o.order_status = 'delivered'
             AND o.order_delivered_customer_date IS NOT NULL
             AND o.order_estimated_delivery_date IS NOT NULL
       ), 0) AS late_delivery_rate_pct
FROM category_orders co
JOIN olist_orders o ON o.order_id = co.order_id
GROUP BY co.category_name
HAVING COUNT(DISTINCT co.order_id) FILTER (
    WHERE o.order_status = 'delivered'
      AND o.order_delivered_customer_date IS NOT NULL
      AND o.order_estimated_delivery_date IS NOT NULL
) >= 30
ORDER BY late_delivery_rate_pct DESC NULLS LAST, distinct_orders DESC;

-- 8. Monthly delivery performance trend
SELECT DATE_TRUNC('month', order_purchase_timestamp)::DATE AS purchase_month,
       COUNT(DISTINCT order_id) FILTER (
           WHERE order_status = 'delivered'
             AND order_delivered_customer_date IS NOT NULL
             AND order_estimated_delivery_date IS NOT NULL
       ) AS eligible_delivered_orders,
       100.0 * COUNT(DISTINCT order_id) FILTER (
           WHERE order_status = 'delivered'
             AND order_delivered_customer_date IS NOT NULL
             AND order_estimated_delivery_date IS NOT NULL
             AND order_delivered_customer_date > order_estimated_delivery_date
       ) / NULLIF(COUNT(DISTINCT order_id) FILTER (
           WHERE order_status = 'delivered'
             AND order_delivered_customer_date IS NOT NULL
             AND order_estimated_delivery_date IS NOT NULL
       ), 0) AS late_delivery_rate_pct
FROM olist_orders
WHERE order_purchase_timestamp IS NOT NULL
GROUP BY DATE_TRUNC('month', order_purchase_timestamp)
ORDER BY purchase_month;

-- 9. High-volume versus low-volume reliability
SELECT
    CASE WHEN total_orders >= (SELECT volume_median FROM seller_thresholds)
         THEN 'High-volume segment' ELSE 'Low-volume segment' END AS volume_segment,
    COUNT(*) AS seller_count,
    AVG(late_delivery_rate_pct) FILTER (WHERE eligible_delivered_orders >= 30)
        AS avg_late_delivery_rate_pct,
    AVG(cancellation_rate_pct) FILTER (WHERE total_orders >= 30)
        AS avg_cancellation_rate_pct,
    AVG(average_review_score) AS avg_review_score
FROM seller_segmented
GROUP BY CASE WHEN total_orders >= (SELECT volume_median FROM seller_thresholds)
              THEN 'High-volume segment' ELSE 'Low-volume segment' END;

-- 10. Sellers requiring further operational investigation
SELECT seller_id, total_orders, eligible_delivered_orders,
       ROUND(late_delivery_rate_pct::NUMERIC, 2) AS late_delivery_rate_pct,
       ROUND(cancellation_rate_pct::NUMERIC, 2) AS cancellation_rate_pct,
       ROUND(average_review_score::NUMERIC, 2) AS average_review_score,
       reliability_segment
FROM seller_segmented
WHERE reliability_segment = 'Further investigation'
  AND total_orders >= 30
ORDER BY late_delivery_rate_pct DESC NULLS LAST,
         cancellation_rate_pct DESC NULLS LAST,
         total_orders DESC;
