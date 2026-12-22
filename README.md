# Paysim-fraud-data
# Mobile Money Fraud Detection: SQL Server + Power BI

**Author:** Kadiri Nurullahi
**Tools:** SQL Server (SSMS), T-SQL, Power BI (DAX)
**Data:** PaySim-style simulated mobile money transactions (`fraud_detection` sample from the RelationalAI templates repository)

> **In one line:** The company's existing fraud alarm caught **0.10%** of fraud. A simple rule built from patterns in the data catches **97.86%** of fraud and cuts the fraud money that gets through by **89.15%**, at the cost of about 1 false alarm in every 5 flags.

---

## Table of contents

1. [Business problem](#1-business-problem)
2. [The data](#2-the-data)
3. [Loading the data into SQL Server](#3-loading-the-data-into-sql-server)
4. [Data quality checks](#4-data-quality-checks)
5. [Questions I set out to answer](#5-questions-i-set-out-to-answer)
6. [SQL analysis](#6-sql-analysis)
7. [Preparing the data for Power BI](#7-preparing-the-data-for-power-bi)
8. [Dashboard](#8-dashboard)
9. [Key findings](#9-key-findings)
10. [Recommendations](#10-recommendations)
11. [Limitations](#11-limitations)
12. [What I learned](#12-what-i-learned)
13. [Repository structure](#13-repository-structure)

---

## 1. Business problem

A mobile money platform (think of a wallet app where customers deposit, withdraw, transfer and pay) loses money to fraud. The platform already has a fraud alarm. The questions are:

- **How much fraud really happens, and what does it look like?**
- **How good is the existing alarm at catching it?**
- **Can a simple, explainable rule catch more?**

---

## 2. The data

PaySim is a **simulated** dataset based on real logs from a mobile money service. The amounts are in **unspecified local currency units**, so no currency sign is used anywhere in this project.

### Tables

| Table | Columns | What it is |
|---|---|---|
| `transactions` | transaction_id, step, step_ts, trans_type, amount, name_orig, old_balance_orig, new_balance_orig, name_dest, old_balance_dest, new_balance_dest, is_flagged_fraud | Every transaction (16,426 rows) |
| `accounts` | account_id, account_type_prefix | Account type: **C** = customer or consumer, **M** = merchant |
| `train` | transaction_id, step, step_ts, **is_fraud** | Answer key, part 1 |
| `val` | transaction_id, step, step_ts, **is_fraud** | Answer key, part 2 (validation) |
| `test` | transaction_id, step, step_ts | Answers hidden |

### Key columns explained

| Column | Meaning |
|---|---|
| `step` | Hour of the simulation (step 1 = hour 1). Not the account's age. |
| `step_ts` | The same hour as a date and time: `2020-01-01 00:00 + step hours` (e.g. step 397 → 17 Jan 13:00) |
| `trans_type` | CASH_IN (deposit), CASH_OUT (withdrawal), TRANSFER, PAYMENT (to a merchant), DEBIT |
| `old/new_balance_orig` | Sender's balance before and after |
| `old/new_balance_dest` | Receiver's balance before and after |
| `is_flagged_fraud` | **The alarm:** what the platform's system *flagged* |
| `is_fraud` | **The truth:** whether the transaction *really* was fraud (in Train/Val only) |

The most important distinction in the whole project: **`is_fraud` is what happened, `is_flagged_fraud` is what the alarm said.**

### Train / Val / Test

These splits exist for machine learning: a model learns on **Train**, is checked on **Val** (validation), and is tested once on **Test**. For this analysis I don't build a model, so **Train + Val together are the answer key (13,961 labelled rows)** and **Test (2,465 rows) is left out of fraud questions** because its answers are hidden.

---

## 3. Loading the data into SQL Server

I loaded each CSV with SSMS **Import Flat File** and fixed the problems the wizard created

Notes on data types:

- **`step`** had to be a larger whole-number type than `tinyint`, because the simulation runs past hour 255.
- **`amount` and the balance columns** came in as floating-point numbers (e.g. `76550.7421875`). Floats can carry tiny rounding errors, so:
  - balance checks compare with a **tolerance** (`ABS(...) <= 0.01`) instead of exact `=` / `!=`;
  - money results are **cast to `decimal(12,2)`** for clean output (e.g. `CAST(SUM(amount) AS decimal(12,2))`), and percentages to `decimal(5,2)`.
- **`is_fraud` / `is_flagged_fraud`** are **cast to `int`** in the Power BI view, so they can be added up (a `bit` column shows as True/False in Power BI).

---

## 4. Data quality checks

Before trusting any number, I checked that the tables fit together.

### Row counts and step ranges

```sql
SELECT 'train' AS split, MIN(step) AS first_step, MAX(step) AS last_step, COUNT(*) AS num_rows FROM train
UNION ALL
SELECT 'val',  MIN(step), MAX(step), COUNT(*) FROM val
UNION ALL
SELECT 'test', MIN(step), MAX(step), COUNT(*) FROM test;
```

| Table | Rows |
|---|---|
| transactions | 16,426 |
| train + val (labelled) | 13,961 |
| test (unlabelled) | 2,465 |

13,961 + 2,465 = 16,426, so every transaction is accounted for.

```sql
-- Transactions not in Train or Val (should equal the Test count)
SELECT COUNT(*) AS unlabelled_rows
FROM (
    SELECT transaction_id FROM transactions
    EXCEPT
    SELECT transaction_id FROM train
    EXCEPT
    SELECT transaction_id FROM val
) AS leftover;          -- result: 2,465
```

### Do the labels match the transactions?

```sql
SELECT transaction_id, step FROM train
UNION ALL
SELECT transaction_id, step FROM val
EXCEPT
SELECT transaction_id, step FROM transactions;   -- result: 0 rows
```

**0 rows** means every labelled transaction matches the Transactions table on ID and step.

### Broken timestamps in Train/Val

When I first compared `step_ts` as well, **8,135 rows didn't match**. Investigating showed that **7,410 of the 13,961 Train/Val timestamps were NULL**, and the pattern was a **12-hour clock parsing problem**:

| Hour of day | What Train/Val `step_ts` showed |
|---|---|
| 1–11 | Correct |
| 12 | Many showed 00:00 instead of 12:00 |
| 13–23 and 0 | Mostly NULL |

**Fix:** take only `transaction_id` and `is_fraud` from Train/Val, and always use the correct `step_ts` from `transactions`.

### Other things I noticed

- **The sample is ~43% fraud.** Real mobile money fraud is far below 1%. This sample was clearly built with extra fraud on purpose (common when preparing data for machine learning), so fraud *rates* here describe the sample, not the real world.
- **Balances don't always add up.** For example, transaction 3379022 sent 159,225.77 from an account holding 375, yet the balance went to 0. I turned this into a *balance status* check (see Q4 and Q11).
- **Currency is not specified.**

---

## 5. Questions I set out to answer

### Part 1: The overall picture (all 16,426 transactions)
1. How many transactions are there, and what is the total value moved?
2. How do count and value split across transaction types?
3. Which hours of the day and which days are busiest?
4. How often does the **sender's** balance fail to add up?
5. How often does the **receiver's** balance fail to add up?

### Part 2: Real fraud (13,961 labelled rows, `is_fraud`)
6. What is the fraud rate, by count and by value?
7. Which transaction types does fraud happen in, and which have none?
8. How is fraud spread across amount bands?
9. When does fraud happen most, by hour?
10. How often does fraud drain the sender to exactly 0, compared with normal transactions?
11. Are balance mismatches more common in fraud?
12. Do receiving accounts appear in several fraud cases, and are they customers or merchants?

### Part 3: How good is the alarm? (`is_fraud` vs `is_flagged_fraud`)
13. Of all real fraud, what percentage did the alarm catch? *(catch rate / recall)*
14. When the alarm went off, how often was it really fraud? *(precision)*
15. How much fraud money went undetected, and what simple rule would catch more?

**Rule I followed throughout:** if a question mentions fraud, use only the labelled rows, and take the top *and* bottom of every rate from the same rows. Dividing labelled fraud by *all* transactions (Test included) would make fraud look smaller than it is.

---

## 6. SQL analysis

The full script is in [`sql/fraud_analysis.sql`](sql/fraud_analysis.sql). Every fraud question uses the same building block: **stack Val and Train into one answer key, then join it to `transactions`.**

```sql
from (
    select transaction_id, is_fraud from val
    union all
    select transaction_id, is_fraud from train
) as val_train
inner join transactions
    on transactions.transaction_id = val_train.transaction_id
```
`union all` stacks the two answer keys; the `inner join` keeps only labelled transactions, so Test rows are excluded automatically. Only `transaction_id` and `is_fraud` are taken from Val/Train because their `step_ts` is broken.

### Part 1: Overall picture (all transactions)

**Count and value by type, with each type's share** (a subquery gives the overall total):
```sql
select trans_type,
    count(*) as no_of_transaction,
    cast(count(*) * 100.0 / (select count(*) from transactions) as decimal(5,2)) as [Tran count %],
    cast(sum(amount) as decimal(12,2)) as Total_amount,
    cast(sum(amount) * 100.0 / (select sum(amount) from transactions) as decimal(5,2)) as [Amount percentage]
from transactions
group by trans_type;
```

**Busiest hours and days:** `DATEPART(hour, step_ts)` for hour of day and `cast(step_ts as date)` for the date, grouped and ordered by count.

**Sender balance check:**
```sql
case
    when trans_type = 'CASH_IN' and abs(old_balance_orig + amount - new_balance_orig) <= 0.01 then 'Balanced'
    when trans_type = 'CASH_IN' then 'Not balanced'
    when amount > old_balance_orig then 'Impossible transaction'
    when abs(old_balance_orig - amount - new_balance_orig) > 0.01 then 'Not balanced'
    else 'Balanced'
end as Senders_Balance_status
```
- **CASH_IN** adds money to the sender, so the check uses `+`; every other type takes money out.
- `abs(...) > 0.01` ("off by more than 1 kobo") absorbs float rounding.
- The first matching `when` wins, so the order matters.

**Receiver balance check:** the receiver works the other way round. For CASH_IN the receiver (the agent) gives out cash (`old - amount = new`); for every other type the receiver gets money (`old + amount = new`). Merchant receivers (`name_dest like 'M%'`) have no balance recorded, so they get their own label instead of being counted as errors.

### Part 2: Real fraud

**Fraud rate by count and by value** (conditional aggregation):
```sql
select
    count(*) as labelled_transactions,
    sum(case when val_train.is_fraud = 1 then 1 else 0 end) as fraud_transactions,
    cast(sum(case when val_train.is_fraud = 1 then 1 else 0 end) * 100.00 / count(is_fraud) as decimal(6,2)) as fraud_count_percent,
    cast(sum(case when val_train.is_fraud = 1 then amount else 0 end) * 100.00 / sum(amount) as decimal(4,2)) as fraud_volume_percent
from ( ... val_train ... )
```
`* 100.00` avoids integer division. The top and bottom of each rate come from the same joined (labelled) rows.

**By type, amount band, hour and day:** the same pattern with `group by` on `trans_type`, a `case` amount band (`< 10,000`, `< 100,000`, `< 1,000,000`, `1,000,000+`), `DATEPART(hour, ...)` or `cast(step_ts as date)`. The hour and day queries also split by `trans_type` and return the fraud count, fraud rate and fraud amount.

**Did fraud drain the account?**
```sql
select
    val_train.is_fraud,
    count(*) as labelled_transactions,
    sum(case when transactions.old_balance_orig > 0 and transactions.new_balance_orig = 0 then 1 else 0 end) as drained_to_zero,
    cast(sum(case when transactions.old_balance_orig > 0 and transactions.new_balance_orig = 0 then 1 else 0 end) * 100.0
         / count(*) as decimal(5,2)) as percent_drained
from ( ... val_train ... )
group by val_train.is_fraud;
```
"Drained" means the sender **had money before** (`old > 0`) and has **0 after**. An account that was already 0 isn't drained.

**Balance status × fraud:** the balance-status `case` and `is_fraud` are kept as **two separate columns** in `select` and `group by`, so every combination is counted.

**Repeat fraud receivers and their account type** (`left join` keeps receivers missing from `accounts`; `having` filters after grouping):
```sql
select
    transactions.name_dest as receiving_account,
    accounts.account_type_prefix,
    count(*) as fraud_cases,
    cast(sum(transactions.amount) as decimal(12,2)) as fraud_amount_received
from ( ... val_train ... )
inner join transactions on transactions.transaction_id = val_train.transaction_id
left join accounts on accounts.account_id = transactions.name_dest
where val_train.is_fraud = 1
group by transactions.name_dest, accounts.account_type_prefix
having count(*) >= 2
order by fraud_cases desc;      -- 29 accounts, 2 cases each
```

### Part 3: The alarm

**The four outcomes** (caught / missed / false alarm / legit): `group by val_train.is_fraud, transactions.is_flagged_fraud` with a `case` label, count and money volume.

**Catch rate, using a CTE** (`with`), so the join is written once:
```sql
with combined_data as (
    select val_train.is_fraud, transactions.amount, transactions.is_flagged_fraud
    from ( ... val_train ... )
    inner join transactions on transactions.transaction_id = val_train.transaction_id
)
select
    sum(case when is_fraud = 1 then 1 else 0 end) as all_fraud_cases,
    sum(case when is_fraud = 1 and is_flagged_fraud = 1 then 1 else 0 end) as fraud_caught,
    cast(sum(case when is_fraud = 1 and is_flagged_fraud = 1 then 1 else 0 end) * 100.0
         / nullif(sum(case when is_fraud = 1 then 1 else 0 end), 0) as decimal(5,2)) as percent_of_fraud_caught
from combined_data;
```
`nullif(x, 0)` turns a 0 into NULL so a division can never fail with divide-by-zero.

**Fraud money the alarm missed:** sum of `amount` where `is_fraud = 1` and `is_flagged_fraud = 0`, plus its share of all fraud money.

**Precision (Q14) and the new rule (Q15)** were built as DAX measures in Power BI (section 7), because they are easier to compare side by side there and the dashboard needs them anyway.

### Mistakes I made and fixed along the way

| Mistake | Fix |
|---|---|
| Used `is_flagged_fraud` as if it were real fraud | Switched to `is_fraud` from Train/Val; kept the flag only for Part 3 |
| Divided labelled fraud by `SUM(amount)` from **all** transactions | Took the bottom of the fraction from the same joined rows |
| Mixed the fraud label into the balance-status `CASE`, so balanced fraud lost its label | Kept balance status and `is_fraud` as separate columns |
| Treated CASH_IN like money leaving the account | Added CASH_IN rules that use `+` |
| Used `EXCEPT` on `(step, step_ts)` and got 400+ "missing" hours | `EXCEPT` returns distinct rows; the cause was the broken Train/Val timestamps, so I compared on ID and step instead |

---

## 7. Preparing the data for Power BI

### One view instead of many query results

I created a single **row-level view**, so Power BI can slice every chart by any column. My first version left out `amount`, which I noticed when a DAX measure couldn't find it, so I added it with `ALTER VIEW`:

```sql
ALTER VIEW [dbo].[labbelled_transactions] AS
select
    transactions.transaction_id,
    transactions.amount,
    transactions.step_ts,
    transactions.trans_type,
    transactions.old_balance_orig,
    transactions.new_balance_orig,
    transactions.name_dest,
    cast(transactions.is_flagged_fraud as int) as is_flagged_fraud,
    cast(val_train.is_fraud as int) as is_fraud,
    case
        when transactions.amount < 10000 then '1. Small (< 10,000)'
        when transactions.amount < 100000 then '2. Medium (10,000 - 99,999)'
        when transactions.amount < 1000000 then '3. Large (100,000 - 999,999)'
        else '4. Very large (1,000,000+)'
    end as amount_band,
    case
        when transactions.trans_type = 'CASH_IN'
             and abs(transactions.old_balance_orig + transactions.amount - transactions.new_balance_orig) <= 0.01 then 'Balanced'
        when transactions.trans_type = 'CASH_IN' then 'Not balanced'
        when transactions.amount > transactions.old_balance_orig then 'Impossible transaction'
        when abs(transactions.old_balance_orig - transactions.amount - transactions.new_balance_orig) > 0.01 then 'Not balanced'
        else 'Balanced'
    end as balance_status,
    case when transactions.old_balance_orig > 0 and transactions.new_balance_orig = 0 then 1 else 0 end as drained_to_zero
from (
    select transaction_id, is_fraud from val
    union all
    select transaction_id, is_fraud from train
) as val_train
inner join transactions
    on transactions.transaction_id = val_train.transaction_id;
```
The numbers in the band labels ("1.", "2." ...) make the bands sort from small to large instead of alphabetically.

**SQL cleans and labels each row; Power BI counts, divides and charts.** Pre-aggregated views per question would have frozen the numbers and broken cross-filtering.

### Connection: Import, not DirectQuery

- The data is small (16,426 rows) and **static**, so live queries add nothing.
- My SQL Server runs on my laptop. With DirectQuery, a shared report would try to reach my laptop and fail. **Import** carries the data inside the file.
- DirectQuery would suit very large or real-time data, such as live transaction monitoring on a company server.

### Model

Tables loaded: `labbelled_transactions` (view), `transactions`, `accounts`.
Relationship: `labbelled_transactions[name_dest]` → `accounts[account_id]`. I removed the auto-created link between the view and `transactions`, because it added nothing and could confuse filters.

### DAX

**Calculated columns**

```dax
Hour = HOUR(transactions[step_ts])
Txn Date = DATE(YEAR(transactions[step_ts]), MONTH(transactions[step_ts]), DAY(transactions[step_ts]))

Balance Status =                                    -- on transactions (all rows)
VAR old_balance = transactions[old_balance_orig]
VAR amount_sent = transactions[amount]
VAR new_balance = transactions[new_balance_orig]
RETURN SWITCH(TRUE(),
    transactions[trans_type] = "CASH_IN" && ABS(old_balance + amount_sent - new_balance) <= 0.01, "Balanced",
    transactions[trans_type] = "CASH_IN", "Not balanced",
    amount_sent > old_balance, "Impossible transaction",
    ABS(old_balance - amount_sent - new_balance) > 0.01, "Not balanced",
    "Balanced")

Drained Label = IF(labbelled_transactions[drained_to_zero] = 1, "Emptied the account", "Did not empty")

My Rule Flag =
IF(labbelled_transactions[trans_type] IN {"TRANSFER", "CASH_OUT"}
   && labbelled_transactions[old_balance_orig] > 0
   && labbelled_transactions[new_balance_orig] = 0, 1, 0)
```

**Measures**

| Measure | Formula (short) | Meaning |
|---|---|---|
| Labelled Transactions | `COUNTROWS(labbelled_transactions)` | 13,961 |
| Fraud Count | `SUM(is_fraud)` | Fraud cases |
| Fraud Rate % | `DIVIDE([Fraud Count], [Labelled Transactions])` | Share of transactions that are fraud |
| Fraud Amount | `CALCULATE(SUM(amount), is_fraud = 1)` | Fraud money |
| Fraud Value % | `DIVIDE([Fraud Amount], SUM(amount))` | Share of money that is fraud |
| Alarm Caught / Rule Caught | `CALCULATE(COUNTROWS(...), is_fraud = 1, flag = 1)` | Fraud the detector caught |
| Alarm / Rule Catch Rate % | `DIVIDE([Caught], [Fraud Count])` | Of all fraud, how much was caught |
| Alarm / Rule Precision % | `DIVIDE([Caught], [Flags Raised])` | When it fired, how often it was right |
| Fraud Money Missed (Alarm / Rule) | `CALCULATE(SUM(amount), is_fraud = 1, flag = 0)` | Fraud money that slipped through |
| Rule Missed / False Alarms / Correctly Ignored | `CALCULATE(COUNTROWS(...), is_fraud = 1/0, My Rule Flag = 0/1)` | The 2×2 decision grid |
| Fraud Money Reduction % | `DIVIDE([Missed (Alarm)] - [Missed (Rule)], [Missed (Alarm)])` | 89.15% |
| Fraud Receivers | `CALCULATE(DISTINCTCOUNT(name_dest), is_fraud = 1)` | 6,001 accounts |
| Repeat Fraud Receivers | `COUNTROWS(FILTER(VALUES(name_dest), [Fraud Count] >= 2))` | 29 accounts |
| Max Fraud per Receiver | `MAXX(VALUES(name_dest), [Fraud Count])` | 2 |

### Design choices

- **Dark theme:** page `#121212`, cards `#1E1E1E`, text `#E6E6E6` / `#A0A0A0`.
- **Three colours with one meaning each:** blue `#4A90D9` = normal / my rule, amber `#F2A541` = warning / existing alarm, red `#E05A5A` = fraud and losses. Red is kept rare so it draws the eye.
- Bar charts instead of donuts for comparisons, data labels on, display units set to *None* where exact counts matter.

---

## 8. Dashboard

### Page 1: Overview
<img width="1441" height="808" alt="page 1" src="https://github.com/user-attachments/assets/10f0daef-3f5a-46f5-8339-b1b16eabaf63" />

### Page 2: What fraud looks like
<img width="1441" height="808" alt="page 2" src="https://github.com/user-attachments/assets/6687911b-5fbc-4f57-80a6-5b6c3ecd4f8b" />

### Page 3: Existing alarm vs my rule
<img width="1441" height="808" alt="page 3" src="https://github.com/user-attachments/assets/38c2a204-0ffd-4d99-b6f9-7e3d6f70fa31" />

---

## 9. Key findings

### Part 1: Overall picture
- **16,426 transactions** moved **13.55bn**, with an average of **824.87K** per transaction.
- **CASH_OUT (7.1K)** and **TRANSFER (4.8K)** are the most common types, followed by PAYMENT (2.7K), CASH_IN (1.8K) and DEBIT (0.1K).
- **TRANSFER (6.7bn) and CASH_OUT (6.5bn) carry almost all the money.** CASH_IN is 0.3bn, and PAYMENT and DEBIT are close to 0.
- **Busiest hours are 10:00–20:00**, peaking at **19:00 (1,140 transactions)**. The early morning (00:00–08:00) is quiet.
- Activity was high on 1 January and from 5–16 January, and much lower on 2–4 January and after 17 January.
- By value, **11.4bn** passed the sender balance check, while **1.1bn** were "impossible" transactions (sent more than the balance) and **1.0bn** didn't add up.

### Part 2: What fraud looks like
- **6,030 of 13,961 labelled transactions are fraud (43.19%)**, but they make up **85.81% of the money**. Fraudsters go for big amounts.
- **Fraud only happens in TRANSFER (3K) and CASH_OUT (3K).** CASH_IN, DEBIT and PAYMENT have zero fraud. Money only leaves an account through those two types.
- **The bigger the amount, the higher the fraud rate:** Small 11.56% → Medium 27.16% → Large 44.84% → **Very large (1M+) 92.26%**.
- **Fraud happens at night.** The fraud rate is **70–100% between 00:00 and 07:00** (100% at 04:00), compared with roughly **24–32% during the day**. Normal customers are asleep, so night-time traffic is mostly fraud.
- **Fraud empties accounts.** Transactions that drained the sender to zero had a **76.02%** fraud rate, against **2.08%** for those that didn't.
- **A surprise: fraud has clean balance maths.** "Balanced" transactions had a **72.62%** fraud rate, against 4.46% for "Not balanced" and 0.64% for "Impossible". Fraudsters send the *exact* balance, so the numbers add up, while the messy rows are mostly normal customers. I expected the opposite.
- **Fraud money is spread out.** 6,030 fraud transactions went to **6,001 different accounts**, all customers (C) and no merchants. Only **29 accounts received fraud twice**, and none received more than two. Blocking repeat receivers would barely help.

### Part 3: Existing alarm vs my rule

| | Existing alarm (`is_flagged_fraud`) | My rule (`My Rule Flag`) |
|---|---|---|
| Fraud caught (catch rate) | **0.10%** | **97.86%** |
| Right when it fired (precision) | 100.00% | 80.26% |
| Fraud money missed | **8.68bn** | **941.88M** |

- **The existing alarm fired only about 6 times.** It was never wrong, but it caught almost nothing: an alarm that never fires can't make mistakes, and it also protects no one.
- **My rule:** *flag any TRANSFER or CASH_OUT that takes an account with money down to zero.* Each condition comes from a Part 2 finding (fraud only in those two types, and fraud empties the account).

**My rule's decisions (13,961 labelled transactions):**

| | Rule flagged it | Rule ignored it |
|---|---|---|
| **Really fraud** | ✅ Caught: **5,901** | ❌ Missed: **129** |
| **Not fraud** | ⚠️ False alarm: **1,451** | ✔️ Correctly ignored: **6,480** |

- **Fraud money that gets through drops by 89.15%**: (8.68bn − 0.94bn) ÷ 8.68bn.
- **Trade-off:** 1,451 innocent transactions are flagged, about 1 in every 5 flags.

---

## 10. Recommendations

1. **Replace or supplement the existing alarm** with the drain rule. It catches 97.86% of fraud against 0.10%.
2. **Don't block flagged transactions outright. Add friction instead** (an OTP, a short hold or a call-back for large drains), so the ~1 in 5 innocent customers can confirm and continue.
3. **Tighten checks at night (00:00–07:00)**, when the fraud rate is 70–100% in this sample.
4. **Scale checks by amount**: lighter checks for small drains, stronger ones for Large and 1M+ transactions (fraud rate 44.84% and 92.26%).
5. **Don't rely on balance anomalies to catch fraud.** In this data, mismatches point to normal customers or data issues, not fraud.
6. **Focus on the sender, not the receiver.** Fraud is spread across thousands of receiving accounts, so receiver blocklists won't help much.
7. **Test the rule again on data with a realistic fraud rate.** With fraud below 1%, precision would be much lower and the false-alarm cost higher, so the rule may need extra conditions (such as amount band or time of day).

---

## 11. Limitations

- **Simulated data:** PaySim mimics real behaviour but isn't real.
- **Oversampled fraud:** about 43% fraud versus well under 1% in reality. Rates and precision look better here than they would in production.
- **Same data used to find and test the rule:** the rule was designed and scored on the same 13,961 rows, so its performance may be optimistic. The Test split has no labels, so I couldn't check it on unseen data.
- **Unknown currency:** amounts are in unspecified local units.
- **Data quality:** Train/Val timestamps were partly broken (handled by using the Transactions timestamp), and some balances don't add up.

---

## 12. What I learned

- **Check the data before trusting it:** row counts, `EXCEPT` comparisons and spot-checking individual rows caught a broken timestamp column that would have silently ruined the hourly analysis.
- **Know your label:** confusing the alarm (`is_flagged_fraud`) with the truth (`is_fraud`) would have reversed the whole story.
- **Same rows, top and bottom:** every rate must divide by the same set of rows.
- **SQL:** joins, `UNION ALL` vs `UNION`, `EXCEPT`, subqueries, CTEs, conditional aggregation, `CASE`, `HAVING`, `ABS`, `NULLIF`, views, `ALTER VIEW`, choosing data types.
- **Power BI:** Import vs DirectQuery, row-level views, relationships, calculated columns vs measures, `CALCULATE`, `DIVIDE`, `SWITCH(TRUE())`, `FILTER`/`VALUES`, `MAXX`, and colour with meaning.
- **Precision vs catch rate:** a detector has to be judged on both.

**Next step:** use the Train / Val / Test split as intended and build a machine learning model to compare against the simple rule.

---

## 13. Repository structure

```
├── README.md
├── sql/
│   ├── fraud_analysis.sql          # all queries, Parts 0–3
│   └── create_view_labbelled_transactions.sql
├── powerbi/
│   └── PaySim_fraud_dashboard.pbix
├── images/
│   ├── page1_overview.png
│   ├── page2_fraud_patterns.png
│   └── page3_detection.png
├── LICENSE
└── raw data/
    ├── accounts.csv
    ├── test.csv
    ├── train.csv
    ├── transactions.csv
    └── val.csv
```

---

*Data: PaySim-style simulated mobile money transactions from the RelationalAI templates `fraud_detection` sample. Amounts are in unspecified local currency units.*
