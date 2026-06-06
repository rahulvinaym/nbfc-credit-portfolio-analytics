-- ============================================================
--  NBFC CREDIT PORTFOLIO ANALYTICS
--  Author  : Rahul Mysore Vinay
--  Dataset : Synthetic unsecured lending book (5,000 loans)
--            mimicking a D2C NBFC portfolio (FY22–FY24)
--  Engine  : SQLite-compatible (also runs on PostgreSQL / BigQuery
--            with minor date-function adjustments noted inline)
-- ============================================================
-- Sections:
--   0. Schema & data load
--   1. Portfolio overview
--   2. Cohort analysis — vintage curves by disbursal month
--   3. Bucket distribution & delinquency heatmap
--   4. Roll-rate proxy — bucket by MOB band
--   5. Channel & product credit quality
--   6. Early warning — high-risk segments
--   7. Portfolio unit economics summary
-- ============================================================


-- ============================================================
-- 0. SCHEMA
-- ============================================================

CREATE TABLE IF NOT EXISTS loans (
    loan_id          TEXT PRIMARY KEY,
    disbursal_date   DATE,
    product          TEXT,
    channel          TEXT,
    state            TEXT,
    employment_type  TEXT,
    principal        REAL,
    tenure_months    INTEGER,
    interest_rate    REAL,
    cibil_score      INTEGER,
    current_bucket   TEXT,    -- Current | 1-30 DPD | 31-60 DPD | 61-90 DPD | 90+ DPD | Written Off
    mob              INTEGER, -- Months on Book at snapshot date
    is_closed        INTEGER, -- 1 = closed/written-off
    cohort_month     TEXT     -- YYYY-MM of disbursal
);

CREATE TABLE IF NOT EXISTS repayments (
    repayment_id  TEXT PRIMARY KEY,
    loan_id       TEXT REFERENCES loans(loan_id),
    emi_number    INTEGER,
    due_date      DATE,
    paid_date     DATE,
    emi_amount    REAL,
    delay_days    INTEGER
);


-- ============================================================
-- 1. PORTFOLIO OVERVIEW
--    High-level book snapshot — the first table any credit head
--    or PM looks at in a portfolio review deck.
-- ============================================================

SELECT
    COUNT(*)                                          AS total_loans,
    ROUND(SUM(principal) / 1e7, 2)                   AS total_disbursed_cr,
    ROUND(AVG(principal))                             AS avg_ticket_size,
    ROUND(AVG(cibil_score))                           AS avg_cibil,
    ROUND(AVG(interest_rate), 2)                      AS avg_roi,
    ROUND(AVG(tenure_months), 1)                      AS avg_tenure_months,

    -- Delinquency rate = any DPD bucket / total active
    ROUND(
        100.0 * SUM(CASE WHEN current_bucket != 'Current'
                         AND current_bucket != 'Written Off'
                    THEN 1 ELSE 0 END)
        / COUNT(*), 2
    )                                                 AS dpd_rate_pct,

    ROUND(
        100.0 * SUM(CASE WHEN current_bucket = 'Written Off'
                    THEN 1 ELSE 0 END)
        / COUNT(*), 2
    )                                                 AS write_off_rate_pct

FROM loans;


-- ============================================================
-- 2. COHORT ANALYSIS — VINTAGE DELINQUENCY CURVES
--    Groups loans by disbursal quarter, then shows what
--    percentage of each cohort reached 90+ DPD.
--    Standard vintage curve used in NBFC credit committees.
-- ============================================================

WITH cohort_base AS (
    SELECT
        -- Quarter bucket  (SQLite: use substr; Postgres: DATE_TRUNC)
        CASE
            WHEN CAST(substr(cohort_month, 6, 2) AS INTEGER) BETWEEN 1 AND 3
                THEN substr(cohort_month, 1, 4) || '-Q1'
            WHEN CAST(substr(cohort_month, 6, 2) AS INTEGER) BETWEEN 4 AND 6
                THEN substr(cohort_month, 1, 4) || '-Q2'
            WHEN CAST(substr(cohort_month, 6, 2) AS INTEGER) BETWEEN 7 AND 9
                THEN substr(cohort_month, 1, 4) || '-Q3'
            ELSE substr(cohort_month, 1, 4) || '-Q4'
        END                                        AS cohort_quarter,
        COUNT(*)                                   AS cohort_size,
        ROUND(SUM(principal) / 1e7, 2)            AS cohort_disbursed_cr,
        ROUND(AVG(cibil_score))                    AS avg_cibil,

        -- 90+ DPD includes Written Off (standard credit view)
        SUM(CASE WHEN current_bucket IN ('90+ DPD','Written Off')
                 THEN 1 ELSE 0 END)               AS loans_90dpd_plus,

        ROUND(
            100.0 * SUM(CASE WHEN current_bucket IN ('90+ DPD','Written Off')
                             THEN 1 ELSE 0 END)
            / COUNT(*), 2
        )                                          AS dpd90_rate_pct,

        ROUND(
            100.0 * SUM(CASE WHEN current_bucket = 'Written Off'
                             THEN 1 ELSE 0 END)
            / COUNT(*), 2
        )                                          AS write_off_rate_pct
    FROM loans
    GROUP BY cohort_quarter
)
SELECT *
FROM cohort_base
ORDER BY cohort_quarter;


-- ============================================================
-- 3. BUCKET DISTRIBUTION & DELINQUENCY HEATMAP
--    Shows portfolio spread across DPD buckets, segmented
--    by channel — the classic bucket-wise MIS table.
-- ============================================================

SELECT
    channel,
    COUNT(*)                                               AS total_loans,
    ROUND(SUM(principal) / 1e7, 2)                        AS book_size_cr,

    ROUND(100.0 * SUM(CASE WHEN current_bucket = 'Current'
                      THEN 1 ELSE 0 END) / COUNT(*), 1)   AS pct_current,

    ROUND(100.0 * SUM(CASE WHEN current_bucket = '1-30 DPD'
                      THEN 1 ELSE 0 END) / COUNT(*), 1)   AS pct_1_30_dpd,

    ROUND(100.0 * SUM(CASE WHEN current_bucket = '31-60 DPD'
                      THEN 1 ELSE 0 END) / COUNT(*), 1)   AS pct_31_60_dpd,

    ROUND(100.0 * SUM(CASE WHEN current_bucket = '61-90 DPD'
                      THEN 1 ELSE 0 END) / COUNT(*), 1)   AS pct_61_90_dpd,

    ROUND(100.0 * SUM(CASE WHEN current_bucket IN ('90+ DPD','Written Off')
                      THEN 1 ELSE 0 END) / COUNT(*), 1)   AS pct_90dpd_plus,

    -- NPA proxy (90+DPD + WO)
    ROUND(
        SUM(CASE WHEN current_bucket IN ('90+ DPD','Written Off')
                 THEN principal ELSE 0 END)
        / NULLIF(SUM(principal), 0) * 100, 2
    )                                                      AS npa_pct_by_value

FROM loans
GROUP BY channel
ORDER BY npa_pct_by_value DESC;


-- ============================================================
-- 4. ROLL-RATE PROXY — BUCKET BY MOB BAND
--    Shows how delinquency evolves as loans age.
--    Proxy for a true roll-rate (which needs two snapshots);
--    here we use MOB bands as a vintage proxy.
--    Useful for setting BRE triggers and early-warning thresholds.
-- ============================================================

SELECT
    CASE
        WHEN mob BETWEEN 0  AND  3  THEN '00-03 MOB'
        WHEN mob BETWEEN 4  AND  6  THEN '04-06 MOB'
        WHEN mob BETWEEN 7  AND 12  THEN '07-12 MOB'
        WHEN mob BETWEEN 13 AND 24  THEN '13-24 MOB'
        ELSE '25+ MOB'
    END                                                    AS mob_band,

    COUNT(*)                                               AS loans,
    ROUND(AVG(cibil_score))                                AS avg_cibil,

    ROUND(100.0 * SUM(CASE WHEN current_bucket = 'Current'
                      THEN 1 ELSE 0 END) / COUNT(*), 1)   AS pct_current,

    ROUND(100.0 * SUM(CASE WHEN current_bucket IN
                           ('1-30 DPD','31-60 DPD','61-90 DPD')
                      THEN 1 ELSE 0 END) / COUNT(*), 1)   AS pct_soft_delinquent,

    ROUND(100.0 * SUM(CASE WHEN current_bucket IN ('90+ DPD','Written Off')
                      THEN 1 ELSE 0 END) / COUNT(*), 1)   AS pct_hard_delinquent,

    -- Average delay on paid EMIs in this MOB band
    ROUND(
        (SELECT AVG(r.delay_days)
         FROM repayments r
         JOIN loans l2 ON r.loan_id = l2.loan_id
         WHERE CASE
                 WHEN l2.mob BETWEEN 0  AND  3  THEN '00-03 MOB'
                 WHEN l2.mob BETWEEN 4  AND  6  THEN '04-06 MOB'
                 WHEN l2.mob BETWEEN 7  AND 12  THEN '07-12 MOB'
                 WHEN l2.mob BETWEEN 13 AND 24  THEN '13-24 MOB'
                 ELSE '25+ MOB'
               END =
               CASE
                 WHEN loans.mob BETWEEN 0  AND  3  THEN '00-03 MOB'
                 WHEN loans.mob BETWEEN 4  AND  6  THEN '04-06 MOB'
                 WHEN loans.mob BETWEEN 7  AND 12  THEN '07-12 MOB'
                 WHEN loans.mob BETWEEN 13 AND 24  THEN '13-24 MOB'
                 ELSE '25+ MOB'
               END
        ), 1
    )                                                      AS avg_emi_delay_days

FROM loans
GROUP BY mob_band
ORDER BY mob_band;


-- ============================================================
-- 5. CHANNEL & PRODUCT CREDIT QUALITY
--    Breaks down NPA and avg CIBIL by product × channel.
--    Helps identify which origination channels produce
--    cleaner books — directly feeds BRE eligibility rules.
-- ============================================================

SELECT
    product,
    channel,
    COUNT(*)                                               AS loans,
    ROUND(SUM(principal) / 1e5, 1)                        AS book_lakh,
    ROUND(AVG(cibil_score))                                AS avg_cibil,
    ROUND(AVG(interest_rate), 2)                          AS avg_roi,

    ROUND(
        100.0 * SUM(CASE WHEN current_bucket IN ('90+ DPD','Written Off')
                         THEN 1 ELSE 0 END)
        / COUNT(*), 2
    )                                                      AS npa_rate_pct,

    -- Risk-adjusted yield proxy: ROI penalised by NPA rate
    ROUND(
        AVG(interest_rate) * (1 -
            SUM(CASE WHEN current_bucket IN ('90+ DPD','Written Off')
                     THEN 1 ELSE 0 END) * 1.0 / COUNT(*)
        ), 2
    )                                                      AS risk_adj_yield

FROM loans
GROUP BY product, channel
ORDER BY npa_rate_pct DESC;


-- ============================================================
-- 6. EARLY WARNING — HIGH-RISK SEGMENT FLAGS
--    Identifies loan segments most likely to deteriorate.
--    Logic mirrors what a BRE would encode as rejection /
--    tighter-underwriting triggers.
-- ============================================================

WITH risk_flags AS (
    SELECT
        loan_id,
        principal,
        cibil_score,
        employment_type,
        channel,
        current_bucket,
        mob,

        -- Flag 1: Low CIBIL
        CASE WHEN cibil_score < 650 THEN 1 ELSE 0 END      AS flag_low_cibil,

        -- Flag 2: High-risk employment
        CASE WHEN employment_type = 'SENP'  THEN 1 ELSE 0 END AS flag_senp,

        -- Flag 3: DSA channel (historically higher delinquency)
        CASE WHEN channel = 'DSA'           THEN 1 ELSE 0 END AS flag_dsa,

        -- Flag 4: Already delinquent
        CASE WHEN current_bucket NOT IN ('Current','Written Off')
             THEN 1 ELSE 0 END                              AS flag_delinquent,

        -- Composite risk score (simple additive — BRE proxy)
        (CASE WHEN cibil_score < 650        THEN 2 ELSE 0 END +
         CASE WHEN cibil_score < 700        THEN 1 ELSE 0 END +
         CASE WHEN employment_type = 'SENP' THEN 1 ELSE 0 END +
         CASE WHEN channel = 'DSA'          THEN 1 ELSE 0 END +
         CASE WHEN mob > 12
               AND current_bucket != 'Current' THEN 2 ELSE 0 END
        )                                                   AS composite_risk_score
    FROM loans
)
SELECT
    composite_risk_score,
    COUNT(*)                                               AS loans,
    ROUND(AVG(cibil_score))                                AS avg_cibil,
    ROUND(SUM(principal) / 1e5, 1)                        AS book_lakh,
    ROUND(100.0 * SUM(flag_delinquent) / COUNT(*), 1)     AS delinquency_pct,
    ROUND(
        100.0 * SUM(CASE WHEN current_bucket IN ('90+ DPD','Written Off')
                         THEN 1 ELSE 0 END)
        / COUNT(*), 1
    )                                                      AS npa_pct
FROM risk_flags
GROUP BY composite_risk_score
ORDER BY composite_risk_score DESC;


-- ============================================================
-- 7. PORTFOLIO UNIT ECONOMICS SUMMARY
--    The table that goes to the Credit Head / CBO.
--    Revenue (interest earned) vs. credit cost (NPA losses)
--    vs. operating cost proxy — by product.
-- ============================================================

WITH interest_earned AS (
    -- Approximate interest collected = EMI paid × EMI count − principal portion
    SELECT
        l.loan_id,
        l.product,
        l.principal,
        l.interest_rate,
        l.tenure_months,
        l.current_bucket,
        COUNT(r.repayment_id)                              AS emis_paid,
        COALESCE(SUM(r.emi_amount), 0)                     AS total_collected,

        -- Rough interest income = total collected − principal amortised
        -- (simplified; real calc uses amortisation schedule)
        COALESCE(SUM(r.emi_amount), 0)
            - l.principal * (COUNT(r.repayment_id) * 1.0 / l.tenure_months)
                                                           AS est_interest_income

    FROM loans l
    LEFT JOIN repayments r ON l.loan_id = r.loan_id
    GROUP BY l.loan_id
)
SELECT
    product,
    COUNT(*)                                               AS loans,
    ROUND(SUM(principal) / 1e7, 2)                        AS disbursed_cr,

    -- Yield
    ROUND(AVG(interest_rate), 2)                          AS avg_roi_pct,
    ROUND(SUM(est_interest_income) / 1e5, 1)              AS est_interest_income_lakh,

    -- Credit cost: NPA principal at risk
    ROUND(
        SUM(CASE WHEN current_bucket IN ('90+ DPD','Written Off')
                 THEN principal ELSE 0 END) / 1e5, 1
    )                                                      AS npa_principal_at_risk_lakh,

    -- NPA rate by value
    ROUND(
        100.0 * SUM(CASE WHEN current_bucket IN ('90+ DPD','Written Off')
                         THEN principal ELSE 0 END)
        / NULLIF(SUM(principal), 0), 2
    )                                                      AS npa_rate_pct,

    -- Net income proxy (interest earned − NPA losses)
    ROUND(
        (SUM(est_interest_income)
         - SUM(CASE WHEN current_bucket IN ('90+ DPD','Written Off')
                    THEN principal * 0.6   -- 60% loss-given-default assumption
                    ELSE 0 END)
        ) / 1e5, 1
    )                                                      AS net_income_proxy_lakh

FROM interest_earned
GROUP BY product
ORDER BY disbursed_cr DESC;
