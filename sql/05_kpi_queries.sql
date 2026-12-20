/* =====================================================================
   05_kpi_queries.sql
   Project : Olist Delivery & Sales Performance (SQL Server + Power BI)
   Purpose : Answer the 5 business questions with SQL only, on top of the
             clean views from 04_views.sql. These results are also the
             reference values for checking the Power BI DAX measures.

   Business questions
     Q1. What % of orders arrive on or before the estimated date,
         and how does it change month by month?
     Q2. Where are delays concentrated: states, sellers, categories?
     Q3. Is the delay caused by the seller (prep time) or the carrier?
     Q4. How much do late deliveries lower the review score?
     Q5. How do sales (revenue, orders, AOV) move by month and category?

   Techniques used (project requirement)
     CTE ............ Q1, Q2b, Q2c, Q5a, Q5b
     Window function  RANK() in Q2b, SUM() OVER in Q5b, share-of-total in Q4c
     LAG() .......... Q1 (on-time rate MoM), Q5a (revenue MoM)

   Run each query separately (select + F5). Write the result under it.
   ===================================================================== */

USE olist;
GO

/* =====================================================================
   Q1. ON-TIME DELIVERY RATE
   On-time rate = on-time deliveries / valid deliveries
   (valid = status 'delivered' AND delivered date NOT NULL)
   ===================================================================== */

-- Q1a. Overall
SELECT
    SUM(is_valid_delivery)                                        AS valid_deliveries,
    SUM(is_valid_delivery) - SUM(is_late)                         AS on_time,
    SUM(is_late)                                                  AS late,
    CAST(100.0 * (SUM(is_valid_delivery) - SUM(is_late))
               / SUM(is_valid_delivery) AS DECIMAL(5,2))          AS on_time_rate_pct
FROM dbo.vw_fact_orders;
-- Result: 96,203 valid deliveries: 89,672 on time, 6,531 late.
--         On-time rate = 93.21%  (late rate 6.79%).

-- Q1b. By month, with month-over-month change (CTE + LAG)
WITH monthly AS (
    SELECT
        DATEFROMPARTS(YEAR(purchase_date), MONTH(purchase_date), 1)  AS month_start,
        SUM(is_valid_delivery)                                       AS valid_deliveries,
        SUM(is_late)                                                 AS late
    FROM dbo.vw_fact_orders
    GROUP BY DATEFROMPARTS(YEAR(purchase_date), MONTH(purchase_date), 1)
),
rates AS (
    SELECT
        month_start,
        valid_deliveries,
        late,
        CAST(100.0 * (valid_deliveries - late) / NULLIF(valid_deliveries, 0)
             AS DECIMAL(5,2)) AS on_time_rate_pct
    FROM monthly
)
SELECT
    FORMAT(month_start, 'yyyy-MM')                                   AS order_month,
    valid_deliveries,
    late,
    on_time_rate_pct,
    LAG(on_time_rate_pct) OVER (ORDER BY month_start)                AS prev_month_pct,
    on_time_rate_pct - LAG(on_time_rate_pct) OVER (ORDER BY month_start) AS mom_change_pp
FROM rates
ORDER BY month_start;
-- Result: most months are 95-97% on time. Three clear dips:
--           2017-11: 87.60% (-8.2 pp) -> Black Friday month, also the revenue peak
--           2018-02: 85.87% (-8.4 pp) and 2018-03: 81.04% (worst month, 1,328 late)
--         Feb-Mar 2018 is NOT a sales peak, so the dip is not explained by volume.
--         Recovery: 2018-04 95.50% (+14.5 pp), best month 2018-06 98.84%.


/* =====================================================================
   Q2. WHERE ARE DELAYS CONCENTRATED?
   Late rate = late orders / valid deliveries in that group.
   Small groups give noisy rates, so a minimum volume is required.
   ===================================================================== */

-- Q2a. By customer state
SELECT
    c.state,
    SUM(f.is_valid_delivery)                                         AS valid_deliveries,
    SUM(f.is_late)                                                   AS late,
    CAST(100.0 * SUM(f.is_late) / NULLIF(SUM(f.is_valid_delivery), 0)
         AS DECIMAL(5,2))                                            AS late_rate_pct,
    CAST(AVG(f.delivery_days) AS DECIMAL(5,1))                       AS avg_delivery_days
FROM dbo.vw_fact_orders  AS f
JOIN dbo.vw_dim_customer AS c ON c.customer_id = f.customer_id
GROUP BY c.state
ORDER BY late_rate_pct DESC;
-- Result: late rate is highest in the North-East:
--           AL 21.46% | MA 17.53% | SE 15.36% | PI 13.89% | CE 13.83%
--         SP (biggest market, 40,399 deliveries) only 4.50% late, 8.7 days avg.
--         RJ stands out: 12,310 deliveries, 12.14% late -> 1,495 late orders,
--         about 23% of ALL late orders. SP + RJ together = ~51% of late orders.

-- Q2b. Top 10 sellers by late rate (min. 50 delivered orders) - CTE + RANK()
--      Counted per ORDER (an order with 3 items from one seller counts once).
WITH seller_orders AS (
    SELECT
        seller_id,
        COUNT(DISTINCT CASE WHEN is_valid_delivery = 1 THEN order_id END) AS valid_orders,
        COUNT(DISTINCT CASE WHEN is_late = 1           THEN order_id END) AS late_orders
    FROM dbo.vw_fact_order_items
    GROUP BY seller_id
),
ranked AS (
    SELECT
        so.seller_id,
        s.state                                                        AS seller_state,
        so.valid_orders,
        so.late_orders,
        CAST(100.0 * so.late_orders / so.valid_orders AS DECIMAL(5,2)) AS late_rate_pct,
        RANK() OVER (ORDER BY 1.0 * so.late_orders / so.valid_orders DESC) AS late_rank
    FROM seller_orders  AS so
    JOIN dbo.vw_dim_seller AS s ON s.seller_id = so.seller_id
    WHERE so.valid_orders >= 50
)
SELECT *
FROM ranked
WHERE late_rank <= 10
ORDER BY late_rank;
-- Result: worst seller (PR) 30.14% late on 73 orders. 6 of the top 10 are in SP.
--         High-volume problem sellers worth flagging:
--           06a2c3af... (MA) 389 orders, 19.02% late
--           88460e8e... (PR) 246 orders, 17.07% late

-- Q2c. By product category (min. 100 delivered orders)
WITH category_orders AS (
    SELECT
        p.category,
        COUNT(DISTINCT CASE WHEN i.is_valid_delivery = 1 THEN i.order_id END) AS valid_orders,
        COUNT(DISTINCT CASE WHEN i.is_late = 1           THEN i.order_id END) AS late_orders
    FROM dbo.vw_fact_order_items AS i
    JOIN dbo.vw_dim_product      AS p ON p.product_id = i.product_id
    GROUP BY p.category
)
SELECT TOP 15
    category,
    valid_orders,
    late_orders,
    CAST(100.0 * late_orders / valid_orders AS DECIMAL(5,2)) AS late_rate_pct
FROM category_orders
WHERE valid_orders >= 100
ORDER BY late_rate_pct DESC;
-- Result: categories are close together: 7.3%-11.9% late (overall 6.8%).
--         Highest: audio 11.85%, home_confort 9.44%, fashion_underwear_beach 9.40%.
--         Big categories (bed_bath_table, health_beauty) ~7.5%.
--         -> Category is a weak driver compared to geography.


/* =====================================================================
   Q3. SELLER OR CARRIER?
   seller_prep_days = approval -> handed to carrier
   carrier_days     = handed to carrier -> delivered to customer
   Compare both for on-time vs late orders: the part that grows most for
   late orders is the main source of delay.
   ===================================================================== */

-- Q3a. On-time vs late
SELECT
    CASE is_late WHEN 1 THEN 'late' ELSE 'on time' END    AS delivery_group,
    COUNT(*)                                              AS orders,
    CAST(AVG(seller_prep_days) AS DECIMAL(5,1))           AS avg_seller_prep_days,
    CAST(AVG(carrier_days)     AS DECIMAL(5,1))           AS avg_carrier_days,
    CAST(AVG(delivery_days)    AS DECIMAL(5,1))           AS avg_total_days
FROM dbo.vw_fact_orders
WHERE is_valid_delivery = 1
GROUP BY is_late;
-- Result: on time: prep 2.6 d | carrier 8.0 d  | total 11.0 d
--         late   : prep 5.6 d | carrier 27.9 d | total 33.9 d

-- Q3b. Share of the extra time: how many more days do late orders take,
--      and how much of that comes from each part?
WITH grp AS (
    SELECT
        AVG(CASE WHEN is_late = 1 THEN seller_prep_days END) AS prep_late,
        AVG(CASE WHEN is_late = 0 THEN seller_prep_days END) AS prep_ontime,
        AVG(CASE WHEN is_late = 1 THEN carrier_days END)     AS carrier_late,
        AVG(CASE WHEN is_late = 0 THEN carrier_days END)     AS carrier_ontime
    FROM dbo.vw_fact_orders
    WHERE is_valid_delivery = 1
)
SELECT
    CAST(prep_late    - prep_ontime    AS DECIMAL(5,1)) AS extra_prep_days,
    CAST(carrier_late - carrier_ontime AS DECIMAL(5,1)) AS extra_carrier_days,
    CAST(100.0 * (carrier_late - carrier_ontime)
         / ((prep_late - prep_ontime) + (carrier_late - carrier_ontime))
         AS DECIMAL(5,1))                              AS carrier_share_of_extra_pct
FROM grp;
-- Result: late orders take +2.9 days at the seller and +19.9 days in transit.
--         87.2% of the extra time comes from the CARRIER.

-- Q3c. Same split by customer state (is the carrier problem regional?)
SELECT
    c.state,
    COUNT(*)                                            AS valid_deliveries,
    CAST(AVG(f.seller_prep_days) AS DECIMAL(5,1))       AS avg_seller_prep_days,
    CAST(AVG(f.carrier_days)     AS DECIMAL(5,1))       AS avg_carrier_days,
    CAST(100.0 * SUM(f.is_late) / COUNT(*) AS DECIMAL(5,2)) AS late_rate_pct
FROM dbo.vw_fact_orders  AS f
JOIN dbo.vw_dim_customer AS c ON c.customer_id = f.customer_id
WHERE f.is_valid_delivery = 1
GROUP BY c.state
ORDER BY avg_carrier_days DESC;
-- Result: seller prep time is almost constant everywhere (2.3-3.4 days).
--         Carrier time varies a lot: SP 5.6 d, MG/PR 8.8 d ... RR 26.2 d, AP 23.7 d,
--         AM 23.5 d, AL 21.1 d. Distance/region drives the carrier time.


/* =====================================================================
   Q4. IMPACT OF LATE DELIVERY ON REVIEW SCORE
   Only valid deliveries that have a review.
   ===================================================================== */

-- Q4a. Average score: on time vs late
SELECT
    CASE is_late WHEN 1 THEN 'late' ELSE 'on time' END    AS delivery_group,
    COUNT(*)                                              AS reviewed_orders,
    CAST(AVG(1.0 * review_score) AS DECIMAL(4,2))         AS avg_score
FROM dbo.vw_fact_orders
WHERE is_valid_delivery = 1 AND review_score IS NOT NULL
GROUP BY is_late;
-- Result: on time 4.29 vs late 2.27 -> late delivery costs ~2 points (-47%).

-- Q4b. Average score by days late (Page 3 line chart)
SELECT
    delay_bucket,
    COUNT(*)                                              AS reviewed_orders,
    CAST(AVG(1.0 * review_score) AS DECIMAL(4,2))         AS avg_score
FROM dbo.vw_fact_orders
WHERE is_valid_delivery = 1 AND review_score IS NOT NULL
GROUP BY delay_bucket
ORDER BY delay_bucket;
-- Result: 0 (on time) 4.29 | 1-3 days 3.29 | 4-7 days 2.10 | 8+ days 1.70
--         Even 1-3 days late costs a full point; the score keeps falling with each bucket.

-- Q4c. Share of 1-star reviews: on time vs late (window SUM for share)
SELECT
    CASE is_late WHEN 1 THEN 'late' ELSE 'on time' END    AS delivery_group,
    review_score,
    COUNT(*)                                              AS reviews,
    CAST(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (PARTITION BY is_late)
         AS DECIMAL(5,2))                                 AS pct_within_group
FROM dbo.vw_fact_orders
WHERE is_valid_delivery = 1 AND review_score IS NOT NULL
GROUP BY is_late, review_score
ORDER BY is_late, review_score;
-- Result: 1-star share: on time 6.60% vs late 53.78% (about 8x).
--         5-star share: on time 62.27% vs late 16.56%.
--         More than half of late orders get the lowest possible score.


/* =====================================================================
   Q5. SALES PERFORMANCE
   Revenue = SUM(price), freight excluded.  AOV = revenue / distinct orders.
   ===================================================================== */

-- Q5a. Monthly revenue, orders, AOV and revenue MoM growth (CTE + LAG)
WITH monthly AS (
    SELECT
        DATEFROMPARTS(YEAR(purchase_date), MONTH(purchase_date), 1) AS month_start,
        SUM(price)                                                  AS revenue,
        COUNT(DISTINCT order_id)                                    AS orders
    FROM dbo.vw_fact_order_items
    GROUP BY DATEFROMPARTS(YEAR(purchase_date), MONTH(purchase_date), 1)
)
SELECT
    FORMAT(month_start, 'yyyy-MM')                                   AS order_month,
    revenue,
    orders,
    CAST(revenue / orders AS DECIMAL(10,2))                          AS aov,
    LAG(revenue) OVER (ORDER BY month_start)                         AS prev_revenue,
    CAST(100.0 * (revenue - LAG(revenue) OVER (ORDER BY month_start))
         / NULLIF(LAG(revenue) OVER (ORDER BY month_start), 0)
         AS DECIMAL(6,2))                                            AS revenue_mom_pct
FROM monthly
ORDER BY month_start;
-- Result: revenue grew from 120K (2017-01) to a peak of 1.01M in 2017-11
--         (+52% MoM, Black Friday). 2018 is a plateau of ~0.84M-1.0M per month.
--         AOV is stable between 125 and 153 -> growth came from MORE ORDERS,
--         not bigger baskets.

-- Q5b. Top 10 categories by revenue, with share of total (CTE + window SUM)
WITH cat AS (
    SELECT
        p.category,
        SUM(i.price)               AS revenue,
        COUNT(DISTINCT i.order_id) AS orders
    FROM dbo.vw_fact_order_items AS i
    JOIN dbo.vw_dim_product      AS p ON p.product_id = i.product_id
    GROUP BY p.category
)
SELECT TOP 10
    category,
    revenue,
    orders,
    CAST(revenue / orders AS DECIMAL(10,2))                          AS aov,
    CAST(100.0 * revenue / SUM(revenue) OVER () AS DECIMAL(5,2))     AS revenue_share_pct
FROM cat
ORDER BY revenue DESC;
-- Result: health_beauty 9.26% | watches_gifts 8.87% | bed_bath_table 7.65% |
--         sports_leisure 7.27% | computers_accessories 6.72% ...
--         Top 10 = 62.4% of revenue. watches_gifts has the highest AOV (213.85),
--         bed_bath_table the most orders (9,412) but a low AOV (110.13).
-- Note: SUM(revenue) OVER () is computed before TOP, so the share is
--       of ALL categories, not only the top 10.


/* =====================================================================
   KEY FINDINGS  (used in the README and the dashboard headlines)
   Period: 2017-01 to 2018-08, 99,092 orders, 96,203 valid deliveries.
   ---------------------------------------------------------------------
   1. On-time rate: 93.21% overall, but it dropped to 87.6% in Black Friday
      month (2017-11) and to 81.0% in March 2018, the worst month.
   2. Where delays concentrate: geography. North-East states are 3-5x worse
      than SP (AL 21.5%, MA 17.5% vs SP 4.5%). RJ alone holds ~23% of all
      late orders. Categories differ little (7-12%).
   3. Seller vs carrier: 87% of the extra time in late orders is spent in
      transit (+19.9 days) vs +2.9 days at the seller. Seller prep time is
      ~3 days in every state; carrier time ranges from 5.6 (SP) to 26 days.
   4. Review impact: late orders score 2.27 vs 4.29 on time. 54% of late
      orders get 1 star (vs 7% on time). Even 1-3 days late costs 1 point.
   5. Sales: revenue grew ~8x from Jan 2017 to the Nov 2017 peak (1.01M) and
      plateaued at ~0.9M/month in 2018. AOV is flat (~137), so growth came
      from order volume. Top 10 categories = 62% of revenue.
   ===================================================================== */