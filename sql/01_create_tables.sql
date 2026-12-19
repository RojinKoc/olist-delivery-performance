/* =====================================================================
   01_create_tables.sql
   Project : Olist Delivery & Sales Performance (SQL Server + Power BI)
   Purpose : Create the 9 raw tables that mirror the Olist Kaggle CSVs.

   Notes
   - Raw tables have NO primary/foreign keys on purpose: we load the CSVs
     as-is first, then check duplicates/NULLs in 03_data_quality.sql.
     (e.g. order_reviews.review_id is NOT unique in the source data.)
   - Dates  -> DATETIME2(0)
   - Money  -> DECIMAL(10,2)
   - Zip code prefixes are VARCHAR to keep leading zeros (e.g. '01037').
   - Product measures are DECIMAL because the CSV stores them as '40.0'.
   - Script is re-runnable: it drops the tables if they already exist.
   ===================================================================== */

USE olist;
GO

/* ---------- Drop (re-run safe) ---------- */
DROP TABLE IF EXISTS dbo.order_items;
DROP TABLE IF EXISTS dbo.order_payments;
DROP TABLE IF EXISTS dbo.order_reviews;
DROP TABLE IF EXISTS dbo.orders;
DROP TABLE IF EXISTS dbo.customers;
DROP TABLE IF EXISTS dbo.sellers;
DROP TABLE IF EXISTS dbo.products;
DROP TABLE IF EXISTS dbo.product_category_name_translation;
DROP TABLE IF EXISTS dbo.geolocation;
GO

/* ---------- 1. customers  (olist_customers_dataset.csv) ---------- */
CREATE TABLE dbo.customers (
    customer_id               CHAR(32)       NOT NULL,
    customer_unique_id        CHAR(32)       NOT NULL,
    customer_zip_code_prefix  VARCHAR(5)     NULL,
    customer_city             NVARCHAR(100)  NULL,
    customer_state            CHAR(2)        NULL
);

/* ---------- 2. geolocation  (olist_geolocation_dataset.csv) ---------- */
CREATE TABLE dbo.geolocation (
    geolocation_zip_code_prefix  VARCHAR(5)     NULL,
    geolocation_lat              FLOAT          NULL,
    geolocation_lng              FLOAT          NULL,
    geolocation_city             NVARCHAR(100)  NULL,
    geolocation_state            CHAR(2)        NULL
);

/* ---------- 3. orders  (olist_orders_dataset.csv) ---------- */
CREATE TABLE dbo.orders (
    order_id                       CHAR(32)      NOT NULL,
    customer_id                    CHAR(32)      NOT NULL,
    order_status                   VARCHAR(20)   NULL,
    order_purchase_timestamp       DATETIME2(0)  NULL,
    order_approved_at              DATETIME2(0)  NULL,
    order_delivered_carrier_date   DATETIME2(0)  NULL,
    order_delivered_customer_date  DATETIME2(0)  NULL,
    order_estimated_delivery_date  DATETIME2(0)  NULL
);

/* ---------- 4. order_items  (olist_order_items_dataset.csv) ---------- */
CREATE TABLE dbo.order_items (
    order_id             CHAR(32)       NOT NULL,
    order_item_id        INT            NOT NULL,   -- item sequence within the order (1, 2, 3...)
    product_id           CHAR(32)       NOT NULL,
    seller_id            CHAR(32)       NOT NULL,
    shipping_limit_date  DATETIME2(0)   NULL,
    price                DECIMAL(10,2)  NULL,
    freight_value        DECIMAL(10,2)  NULL
);

/* ---------- 5. order_payments  (olist_order_payments_dataset.csv) ---------- */
CREATE TABLE dbo.order_payments (
    order_id              CHAR(32)       NOT NULL,
    payment_sequential    INT            NULL,
    payment_type          VARCHAR(20)    NULL,
    payment_installments  INT            NULL,
    payment_value         DECIMAL(10,2)  NULL
);

/* ---------- 6. order_reviews  (olist_order_reviews_dataset.csv) ---------- */
CREATE TABLE dbo.order_reviews (
    review_id                CHAR(32)       NOT NULL,   -- not unique in source!
    order_id                 CHAR(32)       NOT NULL,
    review_score             INT            NULL,
    review_comment_title     NVARCHAR(200)  NULL,
    review_comment_message   NVARCHAR(MAX)  NULL,
    review_creation_date     DATETIME2(0)   NULL,
    review_answer_timestamp  DATETIME2(0)   NULL
);

/* ---------- 7. products  (olist_products_dataset.csv) ---------- */
/* Column names keep the original Kaggle typos ("lenght") so the CSV maps 1:1. */
CREATE TABLE dbo.products (
    product_id                  CHAR(32)       NOT NULL,
    product_category_name       VARCHAR(100)   NULL,
    product_name_lenght         DECIMAL(10,2)  NULL,
    product_description_lenght  DECIMAL(10,2)  NULL,
    product_photos_qty          DECIMAL(10,2)  NULL,
    product_weight_g            DECIMAL(10,2)  NULL,
    product_length_cm           DECIMAL(10,2)  NULL,
    product_height_cm           DECIMAL(10,2)  NULL,
    product_width_cm            DECIMAL(10,2)  NULL
);

/* ---------- 8. sellers  (olist_sellers_dataset.csv) ---------- */
CREATE TABLE dbo.sellers (
    seller_id               CHAR(32)       NOT NULL,
    seller_zip_code_prefix  VARCHAR(5)     NULL,
    seller_city             NVARCHAR(100)  NULL,
    seller_state            CHAR(2)        NULL
);

/* ---------- 9. product_category_name_translation ---------- */
CREATE TABLE dbo.product_category_name_translation (
    product_category_name          VARCHAR(100)  NOT NULL,
    product_category_name_english  VARCHAR(100)  NULL
);
GO

/* ---------- Check: should list 9 tables ---------- */
SELECT TABLE_NAME
FROM INFORMATION_SCHEMA.TABLES
WHERE TABLE_SCHEMA = 'dbo' AND TABLE_TYPE = 'BASE TABLE'
ORDER BY TABLE_NAME;