# NBFC Credit Portfolio Analytics — SQL Project

**Author:** Rahul Mysore Vinay  
**Stack:** SQL (SQLite-compatible · PostgreSQL · BigQuery) · Python (data generation only)  
**Domain:** Unsecured Digital Lending · NBFC Portfolio Management

---

## What This Is

A self-contained SQL analytics project built on a synthetic but realistic NBFC lending book —
5,000 loans, 56,000+ repayment records, modelled after an unsecured D2C digital lending portfolio
(personal loans, consumer durables, two-wheeler loans) across FY22–FY24.

The queries mirror the actual analytical work done in NBFC credit teams: the same tables a
Credit Head reviews in a portfolio review, the same delinquency curves a credit committee
tracks quarter-on-quarter, and the same BRE-signal logic used to tighten underwriting rules.

---

## Project Structure

```
nbfc-credit-analytics/
├── generate_data.py          # Synthetic data generator (run once)
├── loans.csv                 # 5,000 loan records
├── repayments.csv            # 56,000+ EMI repayment records
├── portfolio_analytics.sql   # All 7 analytical queries
└── README.md
```

---

## Dataset Schema

**loans** — one row per disbursed loan

| Column | Description |
|---|---|
| `loan_id` | Unique loan identifier |
| `disbursal_date` | Date of disbursement |
| `product` | Personal Loan / Consumer Durable / Two Wheeler Loan |
| `channel` | D2C App / DSA / Branch / Digital Partner |
| `state` | Indian state of the borrower |
| `employment_type` | Salaried / Self-Employed / SENP |
| `principal` | Loan amount (₹) |
| `tenure_months` | 12 / 18 / 24 / 36 months |
| `interest_rate` | Annual interest rate (%) |
| `cibil_score` | Credit bureau score (550–850) |
| `current_bucket` | Current DPD bucket at snapshot |
| `mob` | Months on Book at snapshot date |
| `cohort_month` | YYYY-MM of disbursal (for vintage analysis) |

**repayments** — one row per EMI paid

| Column | Description |
|---|---|
| `loan_id` | Foreign key to loans |
| `emi_number` | EMI sequence number |
| `due_date` | Scheduled due date |
| `paid_date` | Actual payment date |
| `emi_amount` | EMI value (₹) |
| `delay_days` | Days late (0 = on time) |

---

## Queries

### 1. Portfolio Overview
High-level book snapshot — total disbursals, average ticket, CIBIL, ROI, DPD rate, write-off rate.
The first table in any credit review deck.

**Sample output**
| total_loans | total_disbursed_cr | avg_ticket_size | avg_cibil | avg_roi | dpd_rate_pct | write_off_rate_pct |
|---|---|---|---|---|---|---|
| 5,000 | ₹87.32 Cr | ₹1,74,640 | 708 | 19.23% | 28.54% | 1.58% |

---

### 2. Cohort Analysis — Vintage Delinquency Curves
Groups loans by disbursal quarter and tracks 90+ DPD and write-off rates per cohort.
Standard vintage curve used in NBFC credit committees to spot book quality trends over time.

**Sample output**
| cohort_quarter | cohort_size | disbursed_cr | avg_cibil | dpd90_rate_pct | write_off_rate_pct |
|---|---|---|---|---|---|
| 2022-Q2 | 620 | ₹11.23 Cr | 709 | 4.84% | 1.94% |
| 2023-Q3 | 644 | ₹11.53 Cr | 713 | 3.42% | 1.40% |

---

### 3. Bucket Distribution & Delinquency Heatmap by Channel
Shows portfolio spread across DPD buckets (Current → Written Off), segmented by origination channel.
Directly feeds channel-level BRE eligibility and tightening decisions.

**Key finding from sample data:** DSA channel carries 5.74% NPA by value vs. 3.11% for D2C App —
a 85bps gap that justifies tighter eligibility filters on DSA-sourced loans.

---

### 4. Roll-Rate Proxy — Bucket by MOB Band
Uses MOB bands as a vintage proxy for roll-rate — shows how delinquency evolves as loans age.
Useful for setting BRE triggers and early-warning intervention thresholds.

---

### 5. Channel × Product — Risk-Adjusted Yield
Breaks NPA rate and a risk-adjusted yield proxy down by product × channel combination.
Helps identify which origination-product pairs produce the cleanest books at acceptable yield.

---

### 6. Early Warning — Composite Risk Score
Assigns a composite risk score to each loan based on CIBIL band, employment type, channel,
and MOB-adjusted delinquency status. Models the kind of rule-based signal logic embedded in a BRE.

**Key finding:** Loans with risk score ≥ 6 show 91%+ delinquency — clear threshold for
tighter underwriting or early intervention triggers.

---

### 7. Portfolio Unit Economics by Product
Revenue (estimated interest income) vs. credit cost (NPA principal at risk, 60% LGD assumption)
vs. net income proxy — by product. The table that goes to the CBO.

---

## How to Run

**Option 1 — SQLite (no setup)**
```bash
python generate_data.py          # creates loans.csv + repayments.csv
sqlite3 portfolio.db
.mode csv
.import loans.csv loans
.import repayments.csv repayments
.read portfolio_analytics.sql
```

**Option 2 — Python + pandas (for formatted output)**
```bash
pip install pandas
python generate_data.py
# then run the queries via sqlite3 in-memory (see generate_data.py comments)
```

**Option 3 — PostgreSQL**  
Replace SQLite date functions with `DATE_TRUNC` and `EXTRACT`. All query logic is otherwise identical.

---

## Skills Demonstrated

- Window functions, CTEs, conditional aggregation (`CASE WHEN`)
- Cohort / vintage analysis patterns used in consumer credit
- Bucket-level delinquency tracking (standard NBFC MIS format)
- Composite risk scoring logic (BRE proxy)
- Unit economics modelling (yield, credit cost, LGD)
- Domain: unsecured digital lending, NBFC portfolio management, DPD buckets, MOB analysis

---

*Dataset is fully synthetic. All values are randomly generated and do not represent any real borrower or institution.*
