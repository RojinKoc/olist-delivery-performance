/* =====================================================================
   04_views.sql
   Project : Olist Delivery & Sales Performance (SQL Server + Power BI)
   Purpose : Clean views that Power BI reads. Every rule decided in
             03_data_quality.sql is applied here, in one place.

   Views
     Dimensions : vw_dim_product, vw_dim_customer, vw_dim_seller
     Facts      : vw_fact_order_items, vw_fact_orders

   Notes
   - CREATE OR ALTER makes the script re-runnable.
   - Each CREATE VIEW must be alone in its batch, so every view ends with GO.
   - No ORDER BY inside views: sorting is done by the reader (Power BI).
   ===================================================================== */

USE olist;
GO

/* ---------------------------------------------------------------------
   vw_dim_product
   Grain : one row per product (32,951 rows)
   Rules :
   - Category names translated to English via LEFT JOIN, so no product
     is lost (INNER JOIN would drop 623 products and their sales).
   - 2 categories missing from the translation table -> translated manually.
   - 610 products without a category -> 'unknown'.
   --------------------------------------------------------------------- */
CREATE OR ALTER VIEW dbo.vw_dim_product AS
SELECT
    p.product_id,
    CASE
        WHEN p.product_category_name IS NULL
          OR p.product_category_name = ''                                   THEN 'unknown'
        WHEN t.product_category_name_english IS NOT NULL                    THEN t.product_category_name_english
        WHEN p.product_category_name = 'pc_gamer'                           THEN 'pc_gamer'
        WHEN p.product_category_name = 'portateis_cozinha_e_preparadores_de_alimentos'
                                                                            THEN 'portable_kitchen_food_preparers'
        ELSE p.product_category_name      -- safety net: any future untranslated name
    END                                      AS category,
    COALESCE(p.product_category_name, 'unknown') AS category_pt,
    CAST(p.product_photos_qty AS INT)        AS photos_qty,
    p.product_weight_g                       AS weight_g
FROM dbo.products AS p
LEFT JOIN dbo.product_category_name_translation AS t
       ON t.product_category_name = p.product_category_name;
GO

/* ---- Tests for vw_dim_product (run after creating the view) ----

-- 1. Same row count as products? Expected: 32,951
SELECT COUNT(*) AS rows FROM dbo.vw_dim_product;

-- 2. Any NULL category left? Expected: 0
SELECT COUNT(*) AS null_categories FROM dbo.vw_dim_product WHERE category IS NULL;

-- 3. Manual fixes worked? Expected: unknown 610, pc_gamer 3, portable_kitchen_food_preparers 10
SELECT category, COUNT(*) AS products
FROM dbo.vw_dim_product
WHERE category IN ('unknown', 'pc_gamer', 'portable_kitchen_food_preparers')
GROUP BY category;

-- 4. Full category list. Expected: 74 values (71 translated + 2 manual + 'unknown')
SELECT category, COUNT(*) AS products
FROM dbo.vw_dim_product
GROUP BY category
ORDER BY products DESC;
------------------------------------------------------------------ */


/* ---------------------------------------------------------------------
   vw_dim_customer
   Grain : one row per customer_id (99,441 rows)
   Why customer_id and not customer_unique_id?
   - orders links to customers through customer_id, so the Power BI
     relationship must use it.
   - customer_id is generated per order; customer_unique_id is the real
     person. It is kept as a column so "number of customers" can be
     counted correctly with DISTINCTCOUNT(customer_unique_id).
   --------------------------------------------------------------------- */
CREATE OR ALTER VIEW dbo.vw_dim_customer AS
SELECT
    c.customer_id,
    c.customer_unique_id,
    c.customer_city   AS city,
    c.customer_state  AS state
FROM dbo.customers AS c;
GO

/* ---------------------------------------------------------------------
   vw_dim_seller
   Grain : one row per seller (3,095 rows)
   --------------------------------------------------------------------- */
CREATE OR ALTER VIEW dbo.vw_dim_seller AS
SELECT
    s.seller_id,
    s.seller_city   AS city,
    s.seller_state  AS state
FROM dbo.sellers AS s;
GO

/* ---------------------------------------------------------------------
   vw_fact_orders
   Grain : one row per order, purchased 2017-01-01 .. 2018-08-31
   Rules (from 03_data_quality.sql):
   - Analysis period 2017-01 to 2018-08 (2016 and 2018-09/10 too sparse).
   - Delivery KPIs only for status = 'delivered' AND delivered date NOT NULL
     (is_valid_delivery = 1). For other orders the delivery columns are NULL,
     so AVERAGE/DIVIDE in DAX ignore them automatically.
   - On time = delivered DATE <= estimated DATE. The estimate has no time
     part (00:00:00), so dates are compared, not timestamps.
   - Negative seller-prep / carrier durations (bad timestamps) -> NULL.
   - Reviews: latest review per order (ROW_NUMBER).
   - Payments and items summarised to order level.
   Durations are in days with one decimal (hours / 24).
   --------------------------------------------------------------------- */
CREATE OR ALTER VIEW dbo.vw_fact_orders AS
WITH reviews_ranked AS (
    SELECT
        order_id,
        review_score,
        ROW_NUMBER() OVER (PARTITION BY order_id
                           ORDER BY review_creation_date DESC,
                                    review_answer_timestamp DESC) AS rn
    FROM dbo.order_reviews
),
latest_review AS (
    SELECT order_id, review_score
    FROM reviews_ranked
    WHERE rn = 1
),
payments AS (
    SELECT order_id,
           SUM(payment_value) AS payment_total,
           COUNT(*)           AS payment_count
    FROM dbo.order_payments
    GROUP BY order_id
),
items AS (
    SELECT order_id,
           COUNT(*)                  AS item_count,
           SUM(price)                AS items_revenue,
           SUM(freight_value)        AS freight_total,
           COUNT(DISTINCT seller_id) AS seller_count
    FROM dbo.order_items
    GROUP BY order_id
),
base AS (
    SELECT
        o.*,
        CASE WHEN o.order_status = 'delivered'
              AND o.order_delivered_customer_date IS NOT NULL
             THEN 1 ELSE 0 END AS is_valid_delivery
    FROM dbo.orders AS o
    WHERE o.order_purchase_timestamp >= '20170101'
      AND o.order_purchase_timestamp <  '20180901'
)
SELECT
    b.order_id,
    b.customer_id,
    b.order_status,

    -- dates (purchase_date links to the DAX date table)
    CAST(b.order_purchase_timestamp AS DATE)       AS purchase_date,
    b.order_purchase_timestamp                     AS purchase_ts,
    b.order_approved_at                            AS approved_ts,
    b.order_delivered_carrier_date                 AS carrier_ts,
    b.order_delivered_customer_date                AS delivered_ts,
    CAST(b.order_estimated_delivery_date AS DATE)  AS estimated_date,

    -- flags
    b.is_valid_delivery,
    CASE WHEN b.order_status = 'canceled' THEN 1 ELSE 0 END AS is_canceled,
    CASE WHEN b.is_valid_delivery = 1
         THEN CASE WHEN d.days_vs_estimate > 0 THEN 1 ELSE 0 END
    END                                            AS is_late,

    -- delivery metrics (NULL when not a valid delivery)
    CASE WHEN b.is_valid_delivery = 1
         THEN CAST(DATEDIFF(HOUR, b.order_purchase_timestamp,
                                  b.order_delivered_customer_date) / 24.0 AS DECIMAL(6,1))
    END                                            AS delivery_days,
    CASE WHEN b.is_valid_delivery = 1 AND d.days_vs_estimate > 0
         THEN d.days_vs_estimate
    END                                            AS delay_days,
    CASE WHEN b.is_valid_delivery = 0      THEN NULL
         WHEN d.days_vs_estimate <= 0      THEN '0 (on time)'
         WHEN d.days_vs_estimate <= 3      THEN '1-3 days'
         WHEN d.days_vs_estimate <= 7      THEN '4-7 days'
         ELSE                                   '8+ days'
    END                                            AS delay_bucket,
    CASE WHEN b.is_valid_delivery = 1
          AND b.order_delivered_carrier_date >= b.order_approved_at
         THEN CAST(DATEDIFF(HOUR, b.order_approved_at,
                                  b.order_delivered_carrier_date) / 24.0 AS DECIMAL(6,1))
    END                                            AS seller_prep_days,
    CASE WHEN b.is_valid_delivery = 1
          AND b.order_delivered_customer_date >= b.order_delivered_carrier_date
         THEN CAST(DATEDIFF(HOUR, b.order_delivered_carrier_date,
                                  b.order_delivered_customer_date) / 24.0 AS DECIMAL(6,1))
    END                                            AS carrier_days,

    -- review
    r.review_score,
    CASE WHEN r.order_id IS NULL THEN 0 ELSE 1 END AS has_review,

    -- items and payments (order level)
    COALESCE(i.item_count, 0)                      AS item_count,
    COALESCE(i.items_revenue, 0)                   AS items_revenue,
    COALESCE(i.freight_total, 0)                   AS freight_total,
    COALESCE(i.seller_count, 0)                    AS seller_count,
    p.payment_total,
    p.payment_count
FROM base AS b
CROSS APPLY (
    -- positive = late by N days, 0 or negative = on time
    SELECT DATEDIFF(DAY, CAST(b.order_estimated_delivery_date AS DATE),
                         CAST(b.order_delivered_customer_date AS DATE)) AS days_vs_estimate
) AS d
LEFT JOIN latest_review AS r ON r.order_id = b.order_id
LEFT JOIN payments      AS p ON p.order_id = b.order_id
LEFT JOIN items         AS i ON i.order_id = b.order_id;
GO

/* ---------------------------------------------------------------------
   vw_fact_order_items
   Grain : one row per order item (order_id + order_item_id),
           same period as vw_fact_orders (built on top of it).
   - Revenue = SUM(price), freight excluded (KPI definition).
   - customer_id and purchase_date are carried over so the customer
     dimension and the date table filter this fact too.
   - Delivery flags are copied from the order, so lateness can be analysed
     by seller and by product category (an order can have several sellers).
   --------------------------------------------------------------------- */
CREATE OR ALTER VIEW dbo.vw_fact_order_items AS
SELECT
    i.order_id,
    i.order_item_id,
    i.product_id,
    i.seller_id,
    f.customer_id,
    f.purchase_date,
    f.order_status,
    i.price,
    i.freight_value,
    f.is_valid_delivery,
    f.is_late,
    f.delay_days,
    f.seller_prep_days
FROM dbo.order_items      AS i
JOIN dbo.vw_fact_orders   AS f ON f.order_id = i.order_id;
GO


/* =====================================================================
   TESTS  (select a block and press F5)
   Expected values were checked independently against the raw CSVs.
   ======================================================================

-- T1. Row counts
--     Expected: product 32,951 | customer 99,441 | seller 3,095 |
--               orders 99,092 | order_items 112,279
SELECT 'vw_dim_product'      AS view_name, COUNT(*) AS rows FROM dbo.vw_dim_product      UNION ALL
SELECT 'vw_dim_customer',                  COUNT(*)         FROM dbo.vw_dim_customer     UNION ALL
SELECT 'vw_dim_seller',                    COUNT(*)         FROM dbo.vw_dim_seller       UNION ALL
SELECT 'vw_fact_orders',                   COUNT(*)         FROM dbo.vw_fact_orders      UNION ALL
SELECT 'vw_fact_order_items',              COUNT(*)         FROM dbo.vw_fact_order_items;

-- T2. Keys are unique (duplicates must be 0)
SELECT COUNT(*) - COUNT(DISTINCT order_id) AS dup_orders FROM dbo.vw_fact_orders;
SELECT COUNT(*) - COUNT(DISTINCT CONCAT(order_id, '-', order_item_id)) AS dup_items
FROM dbo.vw_fact_order_items;

-- T3. Headline KPIs (write these down: Power BI DAX must return the same)
--     Expected: valid deliveries 96,203 | late 6,531 | on-time rate 93.21%
--               avg delivery days ~12.5 | cancel rate 0.59%
SELECT
    SUM(is_valid_delivery)                                        AS valid_deliveries,
    SUM(is_late)                                                  AS late_orders,
    CAST(100.0 * (1 - 1.0 * SUM(is_late) / SUM(is_valid_delivery)) AS DECIMAL(5,2)) AS on_time_rate_pct,
    CAST(AVG(delivery_days)  AS DECIMAL(6,2))                     AS avg_delivery_days,
    CAST(AVG(1.0 * delay_days) AS DECIMAL(6,2))                   AS avg_delay_days_late_only,
    CAST(100.0 * SUM(is_canceled) / COUNT(*) AS DECIMAL(5,2))     AS cancel_rate_pct
FROM dbo.vw_fact_orders;

-- T4. Revenue and AOV
--     Expected: revenue 13,541,712.78 | orders with items 98,353 | AOV 137.68
SELECT
    SUM(price)                                   AS revenue,
    COUNT(DISTINCT order_id)                     AS orders_with_items,
    CAST(SUM(price) / COUNT(DISTINCT order_id) AS DECIMAL(10,2)) AS aov
FROM dbo.vw_fact_order_items;

-- T5. Review score: on time vs late (the Page 3 story)
SELECT is_late, COUNT(*) AS orders, CAST(AVG(1.0 * review_score) AS DECIMAL(4,2)) AS avg_score
FROM dbo.vw_fact_orders
WHERE is_valid_delivery = 1 AND review_score IS NOT NULL
GROUP BY is_late;

-- T6. No negative durations left (all must be 0)
SELECT
    SUM(CASE WHEN delivery_days    < 0 THEN 1 ELSE 0 END) AS neg_delivery,
    SUM(CASE WHEN seller_prep_days < 0 THEN 1 ELSE 0 END) AS neg_prep,
    SUM(CASE WHEN carrier_days     < 0 THEN 1 ELSE 0 END) AS neg_carrier
FROM dbo.vw_fact_orders;
====================================================================== */