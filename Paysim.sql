select * from(
	select * from val
	union all
	select * from train)
as Total_transaction;

select * from transactions;
select * from accounts;

SELECT 'train' AS split, MIN(step) AS first_step, MAX(step) AS last_step, COUNT(*) AS num_rows FROM train
UNION ALL
SELECT 'val', MIN(step),MAX(step), COUNT(*) FROM val
UNION ALL
SELECT 'test', MIN(step), MAX(step),         COUNT(*) FROM test;

SELECT transaction_id, step FROM train
UNION ALL
SELECT transaction_id, step FROM val
EXCEPT
SELECT transaction_id, step FROM transactions;

SELECT COUNT(*) AS unlabelled_rows
FROM (
    SELECT transaction_id FROM transactions
    EXCEPT
    SELECT transaction_id FROM train
    EXCEPT
    SELECT transaction_id FROM val
) AS leftover;

--= Part 1: The overall picture (full Transactions table)

--How many transactions are there, and what is the total value moved? 
select count(*) as no_of_transaction, sum(amount) as Total_amount from transactions;

--How do count and value split across transaction types?
select trans_type,
	count(*) as no_of_transaction,
	cast(count(*) * 100.0 / (select count(*) from transactions) as decimal(5,2)) as [Tran count %],
	cast(sum(amount) as decimal(12,2)) as Total_amount,
	cast(sum(amount) * 100.0 / (select sum(amount) from transactions) as decimal(5,2)) as [Amount percentage]
from transactions
group by trans_type;

--Which hours of the day and which days are busiest overall?
--	busy hours
select
	count(*) as transaction_count,
	DATEPART(hour, step_ts) as hrs_of_day,
	cast(sum(amount) as decimal(12,2)) as total_amount
from transactions
group by
	DATEPART(hour, step_ts)
order by transaction_count desc;
--	busy day
select
	cast(step_ts as date) as busy_days,
	count(*) as transaction_count,
	cast(sum(amount) as decimal(12,2)) as transaction_per_day
from transactions
group by cast(step_ts as date)
order by transaction_count desc;

--How often does the sender’s balance fail to add up (old − amount ≠ new)?
select
	case
		when trans_type = 'CASH_IN' and abs(old_balance_orig + amount - new_balance_orig) <= 0.01 then 'Balanced'
		when trans_type = 'CASH_IN' then 'Not balanced'
		when amount > old_balance_orig then 'Impossible transaction'
		when abs(old_balance_orig - amount - new_balance_orig) > 0.01 then 'Not balanced'
		else 'Balanced'
	end as Senders_Balance_status,
	count(*) as no_of_trans,
	cast(count(*) * 100.0/ (select count(*) from transactions) as decimal(5,2)) as [count percentage]
from transactions
group by
	case
		when trans_type = 'CASH_IN' and abs(old_balance_orig + amount - new_balance_orig) <= 0.01 then 'Balanced'
		when trans_type = 'CASH_IN' then 'Not balanced'
		when amount > old_balance_orig then 'Impossible transaction'
		when abs(old_balance_orig - amount - new_balance_orig) > 0.01 then 'Not balanced'
		else 'Balanced'
	end;

--How often does the receiver’s balance fail to add up (old + amount ≠ new)?
select
    case
        when transactions.name_dest like 'M%' then 'Merchant (no balance recorded)'
        when transactions.trans_type = 'CASH_IN'
             and abs(transactions.old_balance_dest - transactions.amount - transactions.new_balance_dest) <= 0.01 then 'Balanced'
        when transactions.trans_type = 'CASH_IN' then 'Not balanced'
        when abs(transactions.old_balance_dest + transactions.amount - transactions.new_balance_dest) <= 0.01 then 'Balanced'
        else 'Not balanced'
    end as receiver_balance_status,
    count(*) as no_of_transactions,
    cast(count(*) * 100.0 / (select count(*) from transactions) as decimal(5,2)) as percent_of_all
from transactions
group by
    case
        when transactions.name_dest like 'M%' then 'Merchant (no balance recorded)'
        when transactions.trans_type = 'CASH_IN'
             and abs(transactions.old_balance_dest - transactions.amount - transactions.new_balance_dest) <= 0.01 then 'Balanced'
        when transactions.trans_type = 'CASH_IN' then 'Not balanced'
        when abs(transactions.old_balance_dest + transactions.amount - transactions.new_balance_dest) <= 0.01 then 'Balanced'
        else 'Not balanced'
    end
order by no_of_transactions desc;

--= Part 2: Real fraud (labelled table, is_fraud)
--What is the real fraud rate, by count and by value?
select
	count(*) as labelled_transactions,
    sum(case when val_train.is_fraud = 1 then 1 else 0 end) as fraud_transactions,
	 cast(sum(case when val_train.is_fraud = 1 then 1 else 0 end) * 100.00 / count(is_fraud) as decimal(6,2)) as fraud_count_percent,
	 cast(sum(case when val_train.is_fraud = 1 then amount else 0 end) * 100.00 / sum(amount) as decimal(4,2)) as fraud_volume_percent
from(
	select * from val
	union all
	select * from train) as val_train
	inner join transactions
	on transactions.transaction_id = val_train.transaction_id

--Which transaction types does fraud happen in, and which have none?
 select transactions.trans_type,
	 cast(sum(case when trans_join.is_fraud = 1 then 1 else 0 end) * 100.00 / count(is_fraud) as decimal(6,2)) as fraud_count_percent,
	 cast(sum(case when trans_join.is_fraud = 1 then amount else 0 end) * 100.00 / sum(amount) as decimal(4,2)) as fraud_volume_percent
 from(
	select * from val
	union all
	select * from train) as trans_join
	inner join transactions
	on transactions.transaction_id = trans_join.transaction_id
group by transactions.trans_type;
 
--How is fraud spread across amount bands?
select count(*) as no_of_trasactions,
	case
		when transactions.amount < 10000 then 'Small amount <10,000'
		when transactions.amount < 100000 then 'Medium amount <100,000'
		when transactions.amount < 1000000 then 'Large amount <1,000,000'
		else 'Over a million, Huge amount >1,000,000'
	end as amout_volume, cast(sum(transactions.amount) as decimal(12, 2)) as Money_volume
from (
	select * from val
	union all
	select * from train) as val_train
	inner join transactions
	on transactions.transaction_id = val_train.transaction_id
where val_train.is_fraud = 1
group by
	case
		when transactions.amount < 10000 then 'Small amount <10,000'
		when transactions.amount < 100000 then 'Medium amount <100,000'
		when transactions.amount < 1000000 then 'Large amount <1,000,000'
		else 'Over a million, Huge amount >1,000,000'
		end
order by no_of_trasactions desc;
	
--When does fraud happen most, by hour of day and by day?
-- 1. By Hour
select
    DATEPART(hour, transactions.step_ts) as fraud_hr,
    transactions.trans_type as transaction_type,
    count(*) as labelled_transactions,
    sum(case when val_train.is_fraud = 1 then 1 else 0 end) as fraud_transactions,
    cast(sum(case when val_train.is_fraud = 1 then 1 else 0 end) * 100.0 / count(*) as decimal(5,2)) as fraud_rate,
    cast(sum(case when val_train.is_fraud = 1 then transactions.amount else 0 end) as decimal(12,2)) as fraud_total_amount
from (
    select transaction_id, is_fraud from val
    union all
    select transaction_id, is_fraud from train
) as val_train
inner join transactions
    on transactions.transaction_id = val_train.transaction_id
group by
    DATEPART(hour, transactions.step_ts),
    transactions.trans_type
order by fraud_rate desc;

-- 2. By Day
select
    cast(transactions.step_ts as date) as txn_date,
	transactions.trans_type as transaction_type,
    count(*) as labelled_transactions,
    sum(case when val_train.is_fraud = 1 then 1 else 0 end) as fraud_transactions,
    cast(sum(case when val_train.is_fraud = 1 then 1 else 0 end) * 100.0 / count(*) as decimal(5,2)) as fraud_rate,
    cast(sum(case when val_train.is_fraud = 1 then transactions.amount else 0 end) as decimal(12,2)) as fraud_total_amount
from (
    select transaction_id, is_fraud from val
    union all
    select transaction_id, is_fraud from train
) as val_train
inner join transactions
    on transactions.transaction_id = val_train.transaction_id
group by cast(transactions.step_ts as date), transactions.trans_type
order by fraud_rate desc;

--Fraud sumaary
select concat(count(*), ' account ',
	case
		when val_train.is_fraud = 1 and transactions.new_balance_orig = 0 then 'Fraud detected and account emptied'
		when val_train.is_fraud = 1 then 'Fraud detected'
		when transactions.new_balance_orig = 0 then 'Fraud suspected'
		else 'Account is Good'
	end) as Fraud_summary
from(
	select transaction_id, is_fraud from val
	union all
	select transaction_id, is_fraud from train) as val_train
inner join transactions
	on transactions.transaction_id = val_train.transaction_id
group by
	case
		when val_train.is_fraud = 1 and transactions.new_balance_orig = 0 then 'Fraud detected and account emptied'
		when val_train.is_fraud = 1 then 'Fraud detected'
		when transactions.new_balance_orig = 0 then 'Fraud suspected'
		else 'Account is Good'
	end

--How often does fraud drain the sender to exactly 0, compared with normal transactions?
select
    val_train.is_fraud,
    count(*) as labelled_transactions,
    sum(case when transactions.old_balance_orig > 0 and transactions.new_balance_orig = 0 then 1 else 0 end) as drained_to_zero,
    cast(sum(case when transactions.old_balance_orig > 0 and transactions.new_balance_orig = 0 then 1 else 0 end) * 100.0
         / count(*) as decimal(5,2)) as percent_drained
from (
    select transaction_id, is_fraud from val
    union all
    select transaction_id, is_fraud from train
) as val_train
inner join transactions
    on transactions.transaction_id = val_train.transaction_id
group by val_train.is_fraud;

--Are balance mismatches more common in fraud than in normal transactions?
select
	case
		when transactions.trans_type = 'CASH_IN' and abs(transactions.old_balance_orig + transactions.amount - transactions.new_balance_orig) <= 0.01 then 'Balanced'
		when transactions.trans_type = 'CASH_IN' then 'Not balanced'
		when transactions.amount > transactions.old_balance_orig then 'Impossible transaction'
		when abs(transactions.old_balance_orig - transactions.amount - transactions.new_balance_orig) > 0.01 then 'Not balanced'
		else 'Balanced'
	end as Balance_status,
	Val_train.is_fraud,
	count(*) as Number_of_transactions
from(
	select transaction_id, is_fraud from val
	union all
	select transaction_id, is_fraud from train) as Val_train
inner join transactions
	on transactions.transaction_id = Val_train.transaction_id
group by
	case
		when transactions.trans_type = 'CASH_IN' and abs(transactions.old_balance_orig + transactions.amount - transactions.new_balance_orig) <= 0.01 then 'Balanced'
		when transactions.trans_type = 'CASH_IN' then 'Not balanced'
		when transactions.amount > transactions.old_balance_orig then 'Impossible transaction'
		when abs(transactions.old_balance_orig - transactions.amount - transactions.new_balance_orig) > 0.01 then 'Not balanced'
		else 'Balanced'
	end,
	Val_train.is_fraud
order by Balance_status, Val_train.is_fraud;

--Do certain receiving accounts appear in several fraud cases, and are they customers, merchants or unknown?
select
    transactions.name_dest as receiving_account,
    accounts.account_type_prefix,
    count(*) as fraud_cases,
    cast(sum(transactions.amount) as decimal(12,2)) as fraud_amount_received
from (
    select transaction_id, is_fraud from val
    union all
    select transaction_id, is_fraud from train
) as val_train
inner join transactions
    on transactions.transaction_id = val_train.transaction_id
left join accounts
    on accounts.account_id = transactions.name_dest
where val_train.is_fraud = 1
group by transactions.name_dest, accounts.account_type_prefix
having count(*) >= 2
order by fraud_cases desc;

---Part 3: How good is the alarm? (labelled table, is_fraud vs is_flagged_fraud)
select val_train.is_fraud, transactions.is_flagged_fraud,
	case
		when val_train.is_fraud = 1 and transactions.is_flagged_fraud = 1 then 'Caught the fraud'
		when val_train.is_fraud = 1 and transactions.is_flagged_fraud = 0 then 'Did not catch the fraud'
		when val_train.is_fraud = 0 and transactions.is_flagged_fraud = 1 then 'Fraud case is false'
		else 'No fraud case Really legit'
	end as alarm_outcome,
	count(*) as total_transactions,
	cast(sum(transactions.amount) as decimal(12,2)) as Money_volume
from(
	select * from val
	union all
	select * from train) as val_train
inner join transactions
	on transactions.transaction_id = val_train.transaction_id
group by
	val_train.is_fraud,
	transactions.is_flagged_fraud;

--Of all real fraud cases, what percentage did the alarm catch?
with combined_data as (
    select
        val_train.is_fraud,
        transactions.amount,
        transactions.is_flagged_fraud
    from (
        select transaction_id, is_fraud from val
        union all
        select transaction_id, is_fraud from train
    ) as val_train
    inner join transactions
        on transactions.transaction_id = val_train.transaction_id
)
select
    cast(sum(case when is_fraud = 1 then 1.0 else 0 end) * 100.0 / nullif(count(*), 0) as decimal(5,2)) as [Fraud rate % by Total Transaction],
    cast(sum(case when is_fraud = 1 then amount else 0 end) * 100.0 / nullif(sum(amount), 0) as decimal(5,2)) as [Fraud rate % by Total_amount],
    sum(case when is_fraud = 1 then 1 else 0 end) as all_fraud_cases,
    sum(case when is_fraud = 1 and is_flagged_fraud = 1 then 1 else 0 end) as fraud_caught,
    cast(sum(case when is_fraud = 1 and is_flagged_fraud = 1 then 1 else 0 end) * 100.0
         / nullif(sum(case when is_fraud = 1 then 1 else 0 end), 0) as decimal(5,2)) as percent_of_fraud_caught
from combined_data;

--How much fraud money went undetected, and what simple rule (based on what you found in Part 2) would catch more of it?
-- Q15a. How much fraud money went undetected?
select
    cast(sum(case when val_train.is_fraud = 1 then transactions.amount else 0 end) as decimal(18,2)) as total_fraud_amount,
    cast(sum(case when val_train.is_fraud = 1 and transactions.is_flagged_fraud = 0 then transactions.amount else 0 end) as decimal(18,2)) as fraud_amount_missed,
    cast(sum(case when val_train.is_fraud = 1 and transactions.is_flagged_fraud = 0 then transactions.amount else 0 end) * 100.0
         / nullif(sum(case when val_train.is_fraud = 1 then transactions.amount else 0 end), 0) as decimal(5,2)) as percent_of_fraud_money_missed
from (
    select transaction_id, is_fraud from val
    union all
    select transaction_id, is_fraud from train
) as val_train
inner join transactions
    on transactions.transaction_id = val_train.transaction_id;

----------------------------------------------
----------------------------------------------
--create view labbelled_transactions as

select
	transactions.transaction_id,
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

USE [PaySim]
GO

/****** Object:  View [dbo].[labbelled_transactions]    Script Date: 19/12/2026 12:45:10 ******/
SET ANSI_NULLS ON
GO

SET QUOTED_IDENTIFIER ON
GO

ALTER view [dbo].[labbelled_transactions] as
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
GO

