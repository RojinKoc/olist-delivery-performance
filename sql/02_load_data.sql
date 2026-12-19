/* =====================================================================
   02_load_data.sql
   Project : Olist Delivery & Sales Performance (SQL Server + Power BI)
   Purpose : Load the 9 Olist CSV files into the raw tables
             created by 01_create_tables.sql.

   Before running
   - Download "Brazilian E-Commerce Public Dataset by Olist" from Kaggle
     and unzip all 9 CSVs into C:\olist_data\
   - If you use another folder, replace C:\olist_data\ everywhere
     (Ctrl+H in SSMS).
   - Do NOT keep the files under Desktop/Downloads: the SQL Server service
     account usually cannot read user profile folders (Error 5: Access denied).

   Settings used
   - FORMAT = 'CSV'      : handles quoted fields, commas and line breaks
                           inside review comments
   - CODEPAGE = '65001'  : files are UTF-8 (Portuguese characters)
   - FIRSTROW = 2        : skip the header row
   - ROWTERMINATOR       : 7 files use Unix line endings (0x0a = LF);
                           order_reviews and category_translation use
                           Windows line endings (0x0d0a = CRLF)
   - Script is re-runnable: each table is truncated before loading.
   ===================================================================== */

USE olist;
GO

/* ---------- 1. customers ---------- */
TRUNCATE TABLE dbo.customers;
BULK INSERT dbo.customers
FROM 'C:\olist_data\olist_customers_dataset.csv'
WITH (FORMAT = 'CSV', FIRSTROW = 2, FIELDQUOTE = '"', FIELDTERMINATOR = ',',
      ROWTERMINATOR = '0x0a', CODEPAGE = '65001', TABLOCK);
GO

/* ---------- 2. geolocation (~1M rows, may take ~30 sec) ---------- */
TRUNCATE TABLE dbo.geolocation;
BULK INSERT dbo.geolocation
FROM 'C:\olist_data\olist_geolocation_dataset.csv'
WITH (FORMAT = 'CSV', FIRSTROW = 2, FIELDQUOTE = '"', FIELDTERMINATOR = ',',
      ROWTERMINATOR = '0x0a', CODEPAGE = '65001', TABLOCK);
GO

/* ---------- 3. orders ---------- */
TRUNCATE TABLE dbo.orders;
BULK INSERT dbo.orders
FROM 'C:\olist_data\olist_orders_dataset.csv'
WITH (FORMAT = 'CSV', FIRSTROW = 2, FIELDQUOTE = '"', FIELDTERMINATOR = ',',
      ROWTERMINATOR = '0x0a', CODEPAGE = '65001', TABLOCK);
GO

/* ---------- 4. order_items ---------- */
TRUNCATE TABLE dbo.order_items;
BULK INSERT dbo.order_items
FROM 'C:\olist_data\olist_order_items_dataset.csv'
WITH (FORMAT = 'CSV', FIRSTROW = 2, FIELDQUOTE = '"', FIELDTERMINATOR = ',',
      ROWTERMINATOR = '0x0a', CODEPAGE = '65001', TABLOCK);
GO

/* ---------- 5. order_payments ---------- */
TRUNCATE TABLE dbo.order_payments;
BULK INSERT dbo.order_payments
FROM 'C:\olist_data\olist_order_payments_dataset.csv'
WITH (FORMAT = 'CSV', FIRSTROW = 2, FIELDQUOTE = '"', FIELDTERMINATOR = ',',
      ROWTERMINATOR = '0x0a', CODEPAGE = '65001', TABLOCK);
GO

/* ---------- 6. order_reviews (comments contain commas and line breaks) ---------- */
TRUNCATE TABLE dbo.order_reviews;
BULK INSERT dbo.order_reviews
FROM 'C:\olist_data\olist_order_reviews_dataset.csv'
WITH (FORMAT = 'CSV', FIRSTROW = 2, FIELDQUOTE = '"', FIELDTERMINATOR = ',',
      ROWTERMINATOR = '0x0d0a', CODEPAGE = '65001', TABLOCK);
GO

/* ---------- 7. products ---------- */
TRUNCATE TABLE dbo.products;
BULK INSERT dbo.products
FROM 'C:\olist_data\olist_products_dataset.csv'
WITH (FORMAT = 'CSV', FIRSTROW = 2, FIELDQUOTE = '"', FIELDTERMINATOR = ',',
      ROWTERMINATOR = '0x0a', CODEPAGE = '65001', TABLOCK);
GO

/* ---------- 8. sellers ---------- */
TRUNCATE TABLE dbo.sellers;
BULK INSERT dbo.sellers
FROM 'C:\olist_data\olist_sellers_dataset.csv'
WITH (FORMAT = 'CSV', FIRSTROW = 2, FIELDQUOTE = '"', FIELDTERMINATOR = ',',
      ROWTERMINATOR = '0x0a', CODEPAGE = '65001', TABLOCK);
GO

/* ---------- 9. product_category_name_translation ---------- */
TRUNCATE TABLE dbo.product_category_name_translation;
BULK INSERT dbo.product_category_name_translation
FROM 'C:\olist_data\product_category_name_translation.csv'
WITH (FORMAT = 'CSV', FIRSTROW = 2, FIELDQUOTE = '"', FIELDTERMINATOR = ',',
      ROWTERMINATOR = '0x0d0a', CODEPAGE = '65001', TABLOCK);
GO

/* ---------- Check: row counts vs. expected (Kaggle source) ---------- */
SELECT t.table_name, t.row_count, e.expected,
       CASE WHEN t.row_count = e.expected THEN 'OK' ELSE 'CHECK' END AS status
FROM (
    SELECT 'customers'        AS table_name, COUNT(*) AS row_count FROM dbo.customers        UNION ALL
    SELECT 'geolocation',                    COUNT(*)              FROM dbo.geolocation      UNION ALL
    SELECT 'orders',                         COUNT(*)              FROM dbo.orders           UNION ALL
    SELECT 'order_items',                    COUNT(*)              FROM dbo.order_items      UNION ALL
    SELECT 'order_payments',                 COUNT(*)              FROM dbo.order_payments   UNION ALL
    SELECT 'order_reviews',                  COUNT(*)              FROM dbo.order_reviews    UNION ALL
    SELECT 'products',                       COUNT(*)              FROM dbo.products         UNION ALL
    SELECT 'sellers',                        COUNT(*)              FROM dbo.sellers          UNION ALL
    SELECT 'product_category_name_translation', COUNT(*)           FROM dbo.product_category_name_translation
) AS t
JOIN (VALUES
    ('customers',                          99441),
    ('geolocation',                      1000163),
    ('orders',                             99441),
    ('order_items',                       112650),
    ('order_payments',                    103886),
    ('order_reviews',                      99224),
    ('products',                           32951),
    ('sellers',                             3095),
    ('product_category_name_translation',     71)
) AS e(table_name, expected) ON e.table_name = t.table_name
ORDER BY t.table_name;