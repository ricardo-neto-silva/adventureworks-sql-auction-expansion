# Adventure Works Bicycles — Auction System & Retail Expansion Analysis

Group project (4 members) developed for the *Managing Relational and Non-Relational Data* course, part of the Enterprise Data Science and Analytics postgraduate program at NOVA IMS (2025/2026).

Built on Microsoft's AdventureWorks sample OLTP database, this project addresses two business problems for Adventure Works (AW), a fictional bicycle manufacturer and retailer: **inventory clearance** and **physical retail expansion**. All database work was implemented in **T-SQL on SQL Server 2022**.

## Business Problem 1 — Stock Clearance via Online Auction

AW faces a recurring problem: old bicycle models still in stock when new models are announced each December. To solve this, we designed and implemented an online auction system to clear inventory in the two weeks leading up to Black Friday.

- **Database extension:** a new `Auction` schema with four tables — `Auctions`, `Bids`, `Thresholds`, `StatusMapping` — linked via foreign keys to the existing `Sales` and `Production` schemas.
- **Stored procedures:** five procedures automate the full auction lifecycle — adding products to auction, placing bids, removing products, retrieving bid history, and updating auction status (`Active`, `Sold`, `Expired`, `Cancelled`).
- **Reliability:** every procedure is transaction-wrapped (`BEGIN TRAN` / `COMMIT` / `ROLLBACK`) with `TRY...CATCH` error handling, and row-locking to prevent race conditions during high-concurrency bidding (e.g., Black Friday traffic).
- **Configurability:** bid rules — starting price multipliers, minimum increments, maximum bid caps — live in a `Thresholds` table rather than being hardcoded, so business rules can change without altering the schema.

📄 Script: [`auction.sql`](./auction.sql)

## Business Problem 2 — Brick-and-Mortar Expansion

AW plans to open its first two physical retail stores in the United States, while avoiding direct competition with its 30 largest existing store customers.

- **Analysis:** queried the two most recent years of sales data to identify cities with the highest individual-customer spending, excluding any city where a top-30 store customer is located.
- **Selection criteria:** cross-referenced the resulting shortlist with the [PeopleforBikes 2024 City Ratings](https://cityratings.peopleforbikes.org), population data, and local competition levels (residents per bike shop).
- **Recommendation:**
  - **Berkeley, CA** — high individual-customer spending and strong bike-friendliness score.
  - **Anchorage, AK** — untapped market with high sales potential relative to low existing bike-shop competition.

📄 Script: [`stores.sql`](./stores.sql)

## Repository Structure

```
.
├── auction.sql      # Auction schema + stored procedures (stock clearance)
├── stores.sql        # Sales analysis + city recommendation queries (retail expansion)
└── README.md
```

## Tech Stack

- SQL Server 2022 (Developer Edition)
- T-SQL (stored procedures, temp tables, window functions, transactions)
- AdventureWorks sample database

## My Contribution

I worked as part of a 4-person team. I contributed equally to the design and development of the auction schema and stored procedures, and led the retail expansion analysis, including the sales data querying, city shortlisting, and final store location recommendation.

## Running the Scripts

Both scripts assume a SQL Server instance with the `AdventureWorks` sample database restored and named `AdventureWorks`. Run `auction.sql` first to create the schema and procedures, then `stores.sql` to reproduce the retail-site analysis. Both scripts are idempotent and safe to re-run.
