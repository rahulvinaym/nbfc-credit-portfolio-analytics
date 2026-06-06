"""
generate_data.py
Generates synthetic NBFC lending portfolio data that mimics
an unsecured digital lending book (Chola-style).
Outputs: loans.csv, repayments.csv
"""

import csv, random, datetime, math

random.seed(42)

PRODUCTS      = ["Personal Loan", "Consumer Durable", "Two Wheeler Loan"]
CHANNELS      = ["D2C App", "DSA", "Branch", "Digital Partner"]
STATES        = ["Karnataka", "Tamil Nadu", "Maharashtra", "Telangana",
                 "Andhra Pradesh", "Gujarat", "Rajasthan", "West Bengal"]
BUCKETS       = ["Current", "1-30 DPD", "31-60 DPD", "61-90 DPD", "90+ DPD", "Written Off"]
EMPLOYMENTS   = ["Salaried", "Self-Employed", "SENP"]

def rand_date(start, end):
    delta = end - start
    return start + datetime.timedelta(days=random.randint(0, delta.days))

def credit_score():
    # Weighted toward 650-780 like real NBFC book
    base = random.gauss(710, 60)
    return max(550, min(850, int(base)))

def dpd_bucket(mob, cibil, employment, channel):
    """Simulate realistic bucket distribution based on risk signals."""
    # Higher cibil = lower delinquency
    risk = (850 - cibil) / 300          # 0 (best) → 1 (worst)
    if employment == "SENP":   risk += 0.12
    if channel == "DSA":       risk += 0.08
    if mob < 3:                risk *= 0.4   # too early to delinquent
    risk = max(0, min(1, risk))

    roll = random.random()
    if roll > risk * 0.6:             return "Current"
    elif roll > risk * 0.35:          return "1-30 DPD"
    elif roll > risk * 0.18:          return "31-60 DPD"
    elif roll > risk * 0.08:          return "61-90 DPD"
    elif roll > risk * 0.03:          return "90+ DPD"
    else:                             return "Written Off"

start_date = datetime.date(2022, 4, 1)   # FY22-Q1
end_date   = datetime.date(2024, 3, 31)  # FY24-Q4
today      = datetime.date(2024, 6, 1)

loans = []
for i in range(1, 5001):
    disbursal     = rand_date(start_date, end_date)
    tenure        = random.choice([12, 18, 24, 36])
    principal     = random.choice([25000, 50000, 75000, 100000,
                                   150000, 200000, 300000, 500000])
    cibil         = credit_score()
    emp           = random.choice(EMPLOYMENTS)
    channel       = random.choice(CHANNELS)
    product       = random.choice(PRODUCTS)
    state         = random.choice(STATES)
    rate          = round(random.uniform(14.5, 24.0), 2)
    mob           = (today - disbursal).days // 30   # months on book

    bucket = dpd_bucket(mob, cibil, emp, channel)
    maturity = disbursal + datetime.timedelta(days=tenure * 30)
    closed   = bucket == "Written Off" or (maturity <= today and bucket == "Current")

    loans.append({
        "loan_id":          f"LN{i:05d}",
        "disbursal_date":   disbursal,
        "product":          product,
        "channel":          channel,
        "state":            state,
        "employment_type":  emp,
        "principal":        principal,
        "tenure_months":    tenure,
        "interest_rate":    rate,
        "cibil_score":      cibil,
        "current_bucket":   bucket,
        "mob":              mob,
        "is_closed":        closed,
        "cohort_month":     disbursal.strftime("%Y-%m"),
    })

# ── repayments (one row per EMI paid) ─────────────────────────────
repayments = []
rid = 1
for ln in loans:
    emi_amt = round(
        ln["principal"] * (ln["interest_rate"]/1200) /
        (1 - math.pow(1 + ln["interest_rate"]/1200, -ln["tenure_months"])), 2
    )
    emis_due = min(ln["mob"], ln["tenure_months"])
    # Paid EMIs drop off based on bucket
    paid_ratio = {
        "Current": 1.0, "1-30 DPD": 0.93, "31-60 DPD": 0.78,
        "61-90 DPD": 0.60, "90+ DPD": 0.35, "Written Off": 0.20
    }[ln["current_bucket"]]
    emis_paid = int(emis_due * paid_ratio)

    for m in range(emis_paid):
        pay_date = ln["disbursal_date"] + datetime.timedelta(days=30 * (m + 1))
        # Occasional late payments
        delay = 0
        if random.random() < 0.08:
            delay = random.randint(1, 45)
        repayments.append({
            "repayment_id":  f"RP{rid:07d}",
            "loan_id":       ln["loan_id"],
            "emi_number":    m + 1,
            "due_date":      pay_date,
            "paid_date":     pay_date + datetime.timedelta(days=delay),
            "emi_amount":    emi_amt,
            "delay_days":    delay,
        })
        rid += 1

# ── write CSVs ────────────────────────────────────────────────────
with open("loans.csv", "w", newline="") as f:
    w = csv.DictWriter(f, fieldnames=loans[0].keys())
    w.writeheader(); w.writerows(loans)

with open("repayments.csv", "w", newline="") as f:
    w = csv.DictWriter(f, fieldnames=repayments[0].keys())
    w.writeheader(); w.writerows(repayments)

print(f"loans.csv      → {len(loans):,} rows")
print(f"repayments.csv → {len(repayments):,} rows")
