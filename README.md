# Revenue Leakage & Customer Attrition Cost Analysis

**SQL (PostgreSQL) + Power BI** | 1M+ retail transactions | One dataset, one question, three dashboard pages

**Question:** Customers are going quiet or leaving. How much revenue is that costing, which customers matter most, and is discounting helping to retain them?

## Results at a glance

| Metric | Result |
|---|---|
| Revenue held by At Risk and Churned customers | **29.56%** (about £5.2M of £17.74M) |
| Revenue from the top 10% of customers | **63.89%** |
| Churned customers | 50.85% of customers, but only 19.55% of revenue |
| Active customers | 35.27% of customers, 70.44% of revenue |
| Discounting and retention | No clear link: about 9% to 10% of purchases are discounted for Active, At Risk and Churned customers alike |

**Bottom line:** the revenue at risk is not in the biggest accounts (the top 10 customers are all Active). It sits in the next tier, so win-back effort should go to the 15 highest-value At Risk and Churned customers (about £578K lifetime revenue) rather than a blanket campaign or wider discounts.

![Executive Overview](dashboard/page1_executive_overview.png)

## Key findings

1. **About £5.2M (29.56%) of revenue sits with At Risk (£1.78M) and Churned (£3.47M) customers.**
2. **Revenue is concentrated.** The top 10% of customers generate 63.89% of revenue. Within that group, 74.6% are Active and about 25% (12.6% At Risk, 12.8% Churned) are not.
3. **Most churn is low-value.** Churned customers averaged 3.1 orders against 11.4 for Active customers, and 80.5% of the lowest-revenue decile is Churned.
4. **Win-back targets are identifiable.** The 15 highest-value At Risk and Churned customers hold about £578K of lifetime revenue.
5. **Discounting shows no clear link to retention.**
   - Customers never discounted retain worst (18.5% Active) but average only 2.2 orders, so they are mostly one-time buyers.
   - Often-discounted customers retain worse than rarely discounted ones by customer count (37.1% vs 46.8% Active) but slightly better by revenue (about 76% vs 70% of revenue is Active). They are larger spenders (about £6.7K vs £3.1K per customer), which distorts the comparison.
6. **Revenue is seasonal.** It peaks in November in both years (about £1.17M) and is lowest in February. December 2011 is a partial month because the data ends on 9 December.

## Recommendations

1. Run targeted win-back outreach on the highest-value At Risk and Churned customers, starting with the top 15.
2. Avoid a blanket win-back campaign, because most churned customers are low-frequency, low-value buyers.
3. Do not rely on discounting as a retention tool until it is tested with a controlled comparison.

## Dashboard

| Page | Purpose |
|---|---|
| Executive Overview | KPIs, revenue trend, status split, top customers, status mix by country |
| Attrition & Segments | Revenue concentration by decile, status by decile, recency, win-back list |
| Discount Effectiveness | Retention and revenue by discount cohort, discount rate by status and decile |

![Attrition & Segments](dashboard/page2_attrition_segments.png)
![Discount Effectiveness](dashboard/page3_discount_effectiveness.png)

## Data

- **Source:** Online Retail II (UCI Machine Learning Repository), transactions of a UK online retailer
- **Size:** 1,067,371 rows, 1 Dec 2009 to 9 Dec 2011
- **Fields:** invoice, product code, description, quantity, invoice date, unit price, customer ID, country

## Approach

Data preparation and business logic are in SQL (PostgreSQL 18, pgAdmin 4). Power BI is used for the data model, DAX measures and visuals.

1. **Load and profile.** Loaded the raw file unchanged into `raw_transactions`, then profiled missing IDs, cancellations and invalid quantities.
2. **Clean (`transactions_clean`).** Cast columns to proper types and excluded rows with no customer ID, cancelled invoices (invoice numbers starting with "C"), and zero or negative quantity or price. This removed 261,840 of 1,067,371 rows (24.5%), including 243,007 rows (22.77%) with no customer ID, leaving **805,531 rows** for **5,878 customers**.
3. **Customer metrics (`customer_rfm`).** One row per customer with recency (days since last order), frequency (orders) and monetary value (total spend).
4. **Attrition flag.** Recency is measured against the latest invoice date in the data.

   | Status | Days since last order |
   |---|---|
   | Active | 0 to 45 |
   | At Risk | 46 to 90 |
   | Churned | more than 90 |

   The 45 and 90 day cutoffs are a business rule, not a fitted threshold. The recency distribution is on the Attrition & Segments page.
5. **Discount proxy.** The dataset has no discount field, so discounting is inferred. Each product's median unit price is the reference price (`PERCENTILE_CONT`), and a purchase counts as discounted when its unit price is below that median. Per-purchase discount depth is capped at plus or minus 100% before averaging, because a few extreme prices distorted the averages (one customer showed -498% before the cap). Customers are grouped by the share of purchases discounted: Never (0%), Rarely (up to 10%) and Often (over 10%).
6. **Revenue concentration.** Window functions rank customers by revenue and compute cumulative revenue share.
7. **Power BI model.** `transactions_clean` is linked to the customer-level tables and a `dim_date` table. DAX measures (revenue, at-risk revenue %, retention rate, average discount) respond to the slicers. Revenue deciles, recency buckets and discount cohorts are calculated columns.

## Assumptions and limitations

- Results show association, not cause. No claim is made that discounting changes retention.
- The discount measure is a proxy (price below the product's median price). Bulk or wholesale pricing can look like discounting: about 20% of purchases in the top revenue decile are below the median price, against 7% to 11% in other deciles.
- The 45 and 90 day cutoffs were not tested against alternatives.
- Cancellations were excluded rather than netted against sales.
- Transactions without a customer ID (22.77% of rows) were excluded, so customer-level figures do not cover all revenue.
- Attrition is judged against the last date in the data, so recently acquired customers have had less time to be flagged.
- One retailer over two years, so the results should not be generalised without checking.

## Tools and SQL used

PostgreSQL 18, pgAdmin 4, Power BI Desktop (DAX).
SQL: `CREATE TABLE AS`, type casting, joins, `GROUP BY` aggregates, subqueries, `CASE`, `PERCENTILE_CONT`, window functions (`SUM() OVER`, `ROW_NUMBER`), `GREATEST`/`LEAST`.

## Repository structure

```
├── README.md
├── sql/
│   └── revenue_leakage_analysis.sql
└── dashboard/
    ├── page1_executive_overview.png
    ├── page2_attrition_segments.png
    ├── page3_discount_effectiveness.png
    └── dashboard.pdf
```

## How to reproduce

1. Download Online Retail II from the UCI repository (use the CSV, not the Excel file, because Excel truncates at 1,048,576 rows).
2. Create a PostgreSQL database and import the CSV into `raw_transactions` with the header option on.
3. Run `sql/revenue_leakage_analysis.sql` from top to bottom.
4. Connect Power BI Desktop to the database and refresh.
