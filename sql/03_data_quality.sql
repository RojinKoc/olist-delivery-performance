/* =====================================================================
   03_data_quality.sql
   Project : Olist Delivery & Sales Performance (SQL Server + Power BI)
   Purpose : Check whether the raw data is reliable enough for KPIs.
             Every check is followed by its result and, where needed,
             the decision taken. Results feed the README
             "Data quality notes" section.

   Sections
     1. Duplicates          (is each table's key really unique?)
     2. NULL values         (missing dates, missing categories)
     3. Date logic          (does the order lifecycle make sense?)
     4. Orphan records      (do keys exist in the related table?)
     5. Value ranges        (prices, scores, payment types)
     6. Date coverage       (orders per month, incomplete months)
     7. Decisions summary   (what we keep/exclude in 04_views.sql)

   Run each section separately (select it + F5) to read results easily.
   ===================================================================== */

USE olist;
GO

/* =====================================================================
   1. DUPLICATES
   Pattern: COUNT(*) vs COUNT(DISTINCT key). duplicates > 0 = repeated keys.
   ===================================================================== */

-- 1.1 orders.order_id (grain: one row per order)
SELECT COUNT(*)                              AS total_rows,
       COUNT(DISTINCT order_id)              AS distinct_ids,
       COUNT(*) - COUNT(DISTINCT order_id)   AS duplicates
FROM dbo.orders;
-- Result: 99,441 rows, 0 duplicates. order_id is a valid key.

-- 1.2 customers.customer_id
SELECT COUNT(*)                                AS total_rows,
       COUNT(DISTINCT customer_id)             AS distinct_ids,
       COUNT(*) - COUNT(DISTINCT customer_id)  AS duplicates
FROM dbo.customers;
-- Result: 99,441 rows, 0 duplicates. Same row count as orders:
--         customer_id is generated per order (1 order = 1 customer_id).

-- 1.3 customers.customer_unique_id (the real person)
SELECT COUNT(*)                                       AS total_rows,
       COUNT(DISTINCT customer_unique_id)             AS distinct_ids,
       COUNT(*) - COUNT(DISTINCT customer_unique_id)  AS duplicates
FROM dbo.customers;
-- Result: 96,096 unique people, 3,345 extra rows = repeat purchases.
-- Decision: count customers with customer_unique_id, never customer_id.

-- 1.4 Most frequent repeat customers
SELECT TOP 10 customer_unique_id, COUNT(*) AS order_count
FROM dbo.customers
GROUP BY customer_unique_id
HAVING COUNT(*) > 1
ORDER BY order_count DESC;
-- Result: top customer has 17 orders.

-- 1.5 products.product_id
SELECT COUNT(*)                               AS total_rows,
       COUNT(DISTINCT product_id)             AS distinct_ids,
       COUNT(*) - COUNT(DISTINCT product_id)  AS duplicates
FROM dbo.products;
-- Result: 32,951 rows, 0 duplicates.

-- 1.6 sellers.seller_id
SELECT COUNT(*)                              AS total_rows,
       COUNT(DISTINCT seller_id)             AS distinct_ids,
       COUNT(*) - COUNT(DISTINCT seller_id)  AS duplicates
FROM dbo.sellers;
-- Result: 3,095 rows, 0 duplicates.

-- 1.7 order_items: composite key (order_id + order_item_id)
--     The '-' separator avoids collisions like ('a',11) vs ('a1',1).
SELECT COUNT(*)                                                         AS total_rows,
       COUNT(DISTINCT CONCAT(order_id, '-', order_item_id))             AS distinct_keys,
       COUNT(*) - COUNT(DISTINCT CONCAT(order_id, '-', order_item_id))  AS duplicates
FROM dbo.order_items;
-- Result: 112,650 rows, 0 duplicates. (order_id, order_item_id) is the key.

-- 1.8 order_payments: composite key (order_id + payment_sequential)
SELECT COUNT(*)                                                              AS total_rows,
       COUNT(DISTINCT CONCAT(order_id, '-', payment_sequential))             AS distinct_keys,
       COUNT(*) - COUNT(DISTINCT CONCAT(order_id, '-', payment_sequential))  AS duplicates
FROM dbo.order_payments;
-- Result: 103,886 rows, 0 duplicates. (order_id, payment_sequential) is the key.

-- 1.9 How many orders were paid with more than one payment? (expected, not an error)
SELECT COUNT(*) AS orders_with_multiple_payments
FROM (
    SELECT order_id
    FROM dbo.order_payments
    GROUP BY order_id
    HAVING COUNT(*) > 1
) AS t;
-- Result: 2,961 orders were paid in more than one payment (e.g. card + voucher).
-- Decision: summarise payments to order level in 04_views.sql (SUM payment_value).

-- 1.10 order_reviews.review_id
SELECT COUNT(*)                              AS total_rows,
       COUNT(DISTINCT review_id)             AS distinct_ids,
       COUNT(*) - COUNT(DISTINCT review_id)  AS duplicates
FROM dbo.order_reviews;
-- Result: 99,224 rows, 98,410 distinct review_ids, 814 duplicates.

-- 1.11 Look at a few duplicated review_ids: same review linked to different orders?
WITH dup AS (
    SELECT review_id
    FROM dbo.order_reviews
    GROUP BY review_id
    HAVING COUNT(*) > 1
)
SELECT TOP 20 r.review_id, r.order_id, r.review_score, r.review_creation_date
FROM dbo.order_reviews AS r
JOIN dup ON dup.review_id = r.review_id
ORDER BY r.review_id, r.order_id;
-- Result: duplicated review_ids have the SAME score and date but DIFFERENT orders.
--         One review was written for several orders bought together.
--         Not an error: each order keeps the score.

-- 1.12 order_reviews.order_id: can one order have several reviews?
SELECT COUNT(*)                             AS total_rows,
       COUNT(DISTINCT order_id)             AS distinct_orders,
       COUNT(*) - COUNT(DISTINCT order_id)  AS extra_reviews
FROM dbo.order_reviews;
-- Result: 98,673 orders have a review, 551 extra review rows.

-- 1.13 For orders with several reviews: do the scores disagree?
SELECT COUNT(*)                                                        AS orders_with_multiple_reviews,
       SUM(CASE WHEN min_score <> max_score THEN 1 ELSE 0 END)         AS orders_with_different_scores
FROM (
    SELECT order_id, MIN(review_score) AS min_score, MAX(review_score) AS max_score
    FROM dbo.order_reviews
    GROUP BY order_id
    HAVING COUNT(*) > 1
) AS t;
-- Result: 547 orders have more than one review, 202 of them with different scores.
-- Decision: keep the LATEST review per order (ROW_NUMBER() OVER (PARTITION BY order_id
--           ORDER BY review_creation_date DESC)). It reflects the customer's final opinion.


/* =====================================================================
   2. NULL VALUES
   Pattern: SUM(CASE WHEN col IS NULL THEN 1 ELSE 0 END)
   ===================================================================== */

-- 2.1 NULLs in every orders date column
SELECT
    SUM(CASE WHEN order_purchase_timestamp      IS NULL THEN 1 ELSE 0 END) AS null_purchase,
    SUM(CASE WHEN order_approved_at             IS NULL THEN 1 ELSE 0 END) AS null_approved,
    SUM(CASE WHEN order_delivered_carrier_date  IS NULL THEN 1 ELSE 0 END) AS null_carrier,
    SUM(CASE WHEN order_delivered_customer_date IS NULL THEN 1 ELSE 0 END) AS null_delivered,
    SUM(CASE WHEN order_estimated_delivery_date IS NULL THEN 1 ELSE 0 END) AS null_estimated
FROM dbo.orders;
-- Result: null_purchase 0, null_approved 160, null_carrier 1,783,
--         null_delivered 2,965, null_estimated 0.

-- 2.2 Same check split by order_status (are the NULLs "expected"?)
SELECT
    order_status,
    COUNT(*)                                                                    AS orders,
    SUM(CASE WHEN order_approved_at             IS NULL THEN 1 ELSE 0 END)      AS null_approved,
    SUM(CASE WHEN order_delivered_carrier_date  IS NULL THEN 1 ELSE 0 END)      AS null_carrier,
    SUM(CASE WHEN order_delivered_customer_date IS NULL THEN 1 ELSE 0 END)      AS null_delivered
FROM dbo.orders
GROUP BY order_status
ORDER BY orders DESC;
-- Result: most NULLs are expected (shipped / canceled / unavailable / invoiced /
--         processing orders were never delivered).
--         Unexpected, status = 'delivered': 14 NULL approved, 2 NULL carrier, 8 NULL delivered.
--         Canceled: 625 orders but only 619 NULL delivered -> 6 orders were canceled
--         AFTER delivery (likely returns).

-- 2.3 The unexpected ones: delivered but no delivery date
SELECT order_id, order_status, order_purchase_timestamp,
       order_delivered_carrier_date, order_delivered_customer_date
FROM dbo.orders
WHERE order_status = 'delivered'
  AND order_delivered_customer_date IS NULL;
-- Result: 8 orders (2017-05 to 2018-07). 1 of them also has no carrier date.
-- Decision: exclude these from delivery KPIs (PDF rule: status = 'delivered'
--           AND delivered date IS NOT NULL).

-- 2.4 Products without a category
SELECT COUNT(*) AS products_without_category
FROM dbo.products
WHERE product_category_name IS NULL OR product_category_name = '';
-- Result: 610 products have no category.
-- Decision: label as 'unknown' in vw_dim_product.


/* =====================================================================
   3. DATE LOGIC
   Expected order: purchase -> approved -> carrier -> customer.
   Each column counts rows that break that order.
   ===================================================================== */

-- 3.1 Lifecycle violations
SELECT
    SUM(CASE WHEN order_approved_at             < order_purchase_timestamp     THEN 1 ELSE 0 END) AS approved_before_purchase,
    SUM(CASE WHEN order_delivered_carrier_date  < order_purchase_timestamp     THEN 1 ELSE 0 END) AS carrier_before_purchase,
    SUM(CASE WHEN order_delivered_carrier_date  < order_approved_at            THEN 1 ELSE 0 END) AS carrier_before_approved,
    SUM(CASE WHEN order_delivered_customer_date < order_delivered_carrier_date THEN 1 ELSE 0 END) AS customer_before_carrier,
    SUM(CASE WHEN order_delivered_customer_date < order_purchase_timestamp     THEN 1 ELSE 0 END) AS customer_before_purchase,
    SUM(CASE WHEN order_estimated_delivery_date < order_purchase_timestamp     THEN 1 ELSE 0 END) AS estimate_before_purchase
FROM dbo.orders;
-- Result: approved_before_purchase 0, carrier_before_purchase 166,
--         carrier_before_approved 1,359, customer_before_carrier 23,
--         customer_before_purchase 0, estimate_before_purchase 0.
--   Key point: purchase -> customer delivery has NO violations, so the main KPIs
--   (on-time rate, total delivery days) are safe. Only the intermediate metrics
--   (seller preparation time, carrier time) are affected.
-- Think: carrier_before_approved breaks "seller preparation time" (negative days).
--        customer_before_carrier breaks "carrier time".

-- 3.2 Example rows for the biggest violation (edit the WHERE if another is bigger)
SELECT TOP 10 order_id, order_status,
       order_purchase_timestamp, order_approved_at,
       order_delivered_carrier_date, order_delivered_customer_date,
       DATEDIFF(HOUR, order_approved_at, order_delivered_carrier_date) AS hours_approved_to_carrier
FROM dbo.orders
WHERE order_delivered_carrier_date < order_approved_at
ORDER BY hours_approved_to_carrier;
-- Result: typical pattern: purchase 2017-09-01, carrier 2017-09-04, approval 2017-09-13.
--         The approval timestamp was recorded late; the seller was not early.
--         Worst row: carrier date 2018-01-26 for an order bought 2018-07-16 -> wrong record.
-- Decision: set negative seller-preparation / carrier durations to NULL in
--           vw_fact_orders (about 1.5% of orders). Orders stay in sales KPIs.


/* =====================================================================
   4. ORPHAN RECORDS
   Pattern: LEFT JOIN ... WHERE right.key IS NULL
   ===================================================================== */

-- 4.1 Orders whose customer is missing
SELECT COUNT(*) AS orders_without_customer
FROM dbo.orders AS o
LEFT JOIN dbo.customers AS c ON c.customer_id = o.customer_id
WHERE c.customer_id IS NULL;
-- Result: 0.

-- 4.2 Order items pointing to a missing order / product / seller
SELECT
    SUM(CASE WHEN o.order_id   IS NULL THEN 1 ELSE 0 END) AS items_without_order,
    SUM(CASE WHEN p.product_id IS NULL THEN 1 ELSE 0 END) AS items_without_product,
    SUM(CASE WHEN s.seller_id  IS NULL THEN 1 ELSE 0 END) AS items_without_seller
FROM dbo.order_items AS i
LEFT JOIN dbo.orders   AS o ON o.order_id   = i.order_id
LEFT JOIN dbo.products AS p ON p.product_id = i.product_id
LEFT JOIN dbo.sellers  AS s ON s.seller_id  = i.seller_id;
-- Result: 0 / 0 / 0. Referential integrity is fine.

-- 4.3 Orders without any item (they can't have revenue)
SELECT o.order_status, COUNT(*) AS orders_without_items
FROM dbo.orders AS o
LEFT JOIN dbo.order_items AS i ON i.order_id = o.order_id
WHERE i.order_id IS NULL
GROUP BY o.order_status
ORDER BY orders_without_items DESC;
-- Result: 775 orders have no items: unavailable 603, canceled 164, created 5,
--         invoiced 2, shipped 1. No impact on revenue; they still count in cancel rate.

-- 4.4 Orders without a review / without a payment
SELECT
    (SELECT COUNT(*) FROM dbo.orders AS o
      WHERE NOT EXISTS (SELECT 1 FROM dbo.order_reviews  AS r WHERE r.order_id = o.order_id)) AS orders_without_review,
    (SELECT COUNT(*) FROM dbo.orders AS o
      WHERE NOT EXISTS (SELECT 1 FROM dbo.order_payments AS p WHERE p.order_id = o.order_id)) AS orders_without_payment;
-- Result: 768 orders without a review, 1 order without a payment.
-- Note: orders without a review are excluded from review-score KPIs (not an error).

-- 4.5 Categories with no English translation
SELECT p.product_category_name, COUNT(*) AS products
FROM dbo.products AS p
LEFT JOIN dbo.product_category_name_translation AS t
       ON t.product_category_name = p.product_category_name
WHERE p.product_category_name IS NOT NULL
  AND t.product_category_name IS NULL
GROUP BY p.product_category_name;
-- Result: 2 categories: pc_gamer (3 products),
--         portateis_cozinha_e_preparadores_de_alimentos (10 products).
-- Decision: translate manually in vw_dim_product:
--           pc_gamer -> 'pc_gamer', portateis_cozinha_... -> 'portable_kitchen_food_preparers'.


/* =====================================================================
   5. VALUE RANGES
   ===================================================================== */

-- 5.1 Price and freight ranges
SELECT
    MIN(price)                                          AS min_price,
    MAX(price)                                          AS max_price,
    AVG(price)                                          AS avg_price,
    SUM(CASE WHEN price <= 0 THEN 1 ELSE 0 END)         AS non_positive_price,
    MIN(freight_value)                                  AS min_freight,
    MAX(freight_value)                                  AS max_freight,
    SUM(CASE WHEN freight_value = 0 THEN 1 ELSE 0 END)  AS free_shipping_items
FROM dbo.order_items;
-- Result: price 0.85 - 6,735.00 (avg 120.65), no zero/negative prices.
--         freight 0.00 - 409.68, 383 items with free shipping. Values are plausible.

-- 5.2 Review scores: only 1-5?
SELECT review_score, COUNT(*) AS reviews
FROM dbo.order_reviews
GROUP BY review_score
ORDER BY review_score;
-- Result: only 1-5. 1: 11,424 | 2: 3,151 | 3: 8,179 | 4: 19,142 | 5: 57,328.
--         Polarised: 58% give 5, 11.5% give 1, few in the middle.

-- 5.3 Payment types and suspicious payments
SELECT payment_type,
       COUNT(*)                                              AS payments,
       SUM(CASE WHEN payment_value = 0 THEN 1 ELSE 0 END)    AS zero_value,
       SUM(CASE WHEN payment_installments = 0 THEN 1 ELSE 0 END) AS zero_installments
FROM dbo.order_payments
GROUP BY payment_type
ORDER BY payments DESC;
-- Result: credit_card 76,795 | boleto 19,784 | voucher 5,775 | debit_card 1,529 |
--         not_defined 3. 9 zero-value payments (3 not_defined, 6 voucher),
--         2 credit-card payments with 0 installments. Negligible, kept as is.

-- 5.4 Order status distribution (context for the cancel rate KPI)
SELECT order_status, COUNT(*) AS orders,
       CAST(100.0 * COUNT(*) / SUM(COUNT(*)) OVER () AS DECIMAL(5,2)) AS pct
FROM dbo.orders
GROUP BY order_status
ORDER BY orders DESC;
-- Result: delivered 97.02%, shipped 1.11%, canceled 0.63%, unavailable 0.61%,
--         invoiced 0.32%, processing 0.30%, created 0.01%, approved 0.00%.


/* =====================================================================
   6. DATE COVERAGE
   Incomplete months at the start/end would show fake drops in charts.
   ===================================================================== */

-- 6.1 First and last purchase date
SELECT MIN(order_purchase_timestamp) AS first_order,
       MAX(order_purchase_timestamp) AS last_order
FROM dbo.orders;
-- Result: 2016-09-04 21:15:19 to 2018-10-17 17:30:18.

-- 6.2 Orders per month
SELECT FORMAT(order_purchase_timestamp, 'yyyy-MM')  AS order_month,
       COUNT(*)                                     AS orders,
       SUM(CASE WHEN order_status = 'delivered' THEN 1 ELSE 0 END) AS delivered_orders
FROM dbo.orders
GROUP BY FORMAT(order_purchase_timestamp, 'yyyy-MM')
ORDER BY order_month;
-- Result: 2016-09: 4, 2016-10: 324, 2016-11: no orders, 2016-12: 1.
--         From 2017-01 (800) volume grows steadily to ~6-7k/month in 2018.
--         2018-09: 16 and 2018-10: 4 orders, none delivered.
-- Decision: analysis period = 2017-01 to 2018-08. Earlier/later months are too
--           sparse and would show fake jumps/drops in trend charts.


/* =====================================================================
   7. DECISIONS SUMMARY
   These rules are applied in 04_views.sql and listed in the README.
   ---------------------------------------------------------------------
   - Customers      : count customer_unique_id (customer_id is per order)
   - Payments       : summed to order level (2,961 orders have >1 payment)
   - Reviews        : one score per order = latest review (ROW_NUMBER);
                      547 orders had several reviews, 202 with different scores
   - Delivery KPIs  : only status = 'delivered' AND delivered date NOT NULL
                      (excludes 8 delivered orders with no delivery date)
   - Negative times : seller-prep / carrier durations < 0 set to NULL
                      (1,359 carrier<approved, 166 carrier<purchase,
                       23 customer<carrier); total delivery time unaffected
   - No category    : 610 products labelled 'unknown'
   - Missing translation : 2 categories translated manually
   - Analysis period: 2017-01 to 2018-08 (2016 and 2018-09/10 too sparse)
   - Other notes    : 6 orders canceled after delivery; 768 orders without
                      a review (excluded from score KPIs); 775 orders without
                      items (unavailable/canceled, no revenue impact)
   ===================================================================== */