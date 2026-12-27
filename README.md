# Zippto Night Owl

**Late-night deliveries lost ₹6,31,513.43 over eight weeks.** Each night order earned ₹48.71 before overnight store costs. Those costs averaged ₹70.23 per order, leaving a loss of ₹21.52.

[Read the CFO memo and report](Zippto_Report.pdf) · [Open Tableau](https://public.tableau.com/views/ZipptoNightOwlDeliveryEconomics/NightOwl) · [Ask the data](https://zippto-night-owl-chatbot-2rmu8y9fpunrn8qwkq7nub.streamlit.app/)

## Recommendation

Restore the ₹25 night fee and pause expansion. Free delivery increased orders per assigned customer by 14.85% but reduced contribution before store costs by ₹12.48 per assigned customer.

Keep four night stores each in Bengaluru and Mumbai. In Gurugram and Hyderabad, test three against four for four weeks at the same fee. These two cities accounted for 83.81% of the night loss. Check coverage first. Adopt a change only if city contribution per night improves without a decline in orders or on-time delivery.

**The 14-store scenario still loses ₹1,10,428.92 over 56 nights** under optimistic savings assumptions. Two stores per test city would require average workloads above the historical peaks. The scenarios are estimates. No stores have been assumed to close permanently.

## Review the evidence

| Question | Evidence |
| --- | --- |
| How did 3,40,249 rows become 3,16,981 deliveries? | [Cleaning SQL](sql/Zippto_M1.sql) and [audit](sql/Zippto_M1_Audit.csv) |
| Where did the money go? | [Order economics](sql/Zippto_M2.sql) and report page 3 |
| What are the 12 answers? | [Answers with queries](sql/Zippto_M3_Answers.md) and [runnable SQL](sql/Zippto_M3.sql) |
| Did the fee waiver work? | [Experiment results](sql/Zippto_M4_Readout.md) and [SQL](sql/Zippto_M4.sql) |
| How are the dashboard figures calculated? | [Tableau source query](sql/Zippto_M5.sql) |
| What was recommended and how was AI checked? | [CFO memo on page 1 and AI verification log on page 5](Zippto_Report.pdf) |

The dashboard starts with both day and night orders. Set **Day or night** to **Night** to see 29,343 deliveries and -₹21.52 per order. All dates use IST. Night runs from midnight up to 04:00, excluding 04:00. The post-launch period covers 28 September to 22 November 2026.

## Additional analysis

- [Daytime orders](bonus/Zippto_Bonus1_Fast.sql). Night buyers and everyone else averaged 3.4391 and 3.4373 daytime orders respectively. The difference is inconclusive.
- [Four-week forecast](bonus/Zippto_Bonus2.sql). The last seven nights gave the lower test error. At unchanged fees and coverage, the forecast is 14,152 deliveries across 23 November to 20 December 2026.
- [Ask the data](https://zippto-night-owl-chatbot-2rmu8y9fpunrn8qwkq7nub.streamlit.app/). Try “Why do night deliveries lose money?” Check generated answers against the SQL.
- [Excel simulator](bonus/Zippto_Profitability_Simulator.xlsx) and [scenario SQL](bonus/Zippto_Bonus4.sql). Download the workbook and change the blue inputs. To reproduce the observed result, choose **Current**, set every city to four stores and leave refunds at **No**. The opening scenario uses **Standard 25** and 4 / 3 / 3 / 4 stores in worksheet order. The fee effect is already included. The **Orders kept** input measures how much of that demand remains after reducing coverage.

## Reproduce locally

Use MySQL 8 and the organizer’s original Zippto v1.1 data. The repository excludes customer records, order-level exports, database copies and credentials.

1. Unpack the six source CSV files and `cost_sheet.json` together outside this repository. From the repository root, run `python sql/prepare_import.py "/path/to/unpacked/data"` with Python 3. No Python packages are required.
2. Run the generated `01_import.sql` from that private folder in a fresh MySQL instance without a `zippto_v11` database. Keep the generated file private. If the project database already exists, use a separate clean instance.
3. Run `Zippto_M1.sql` once, in the marked sections. Check the seven source counts and the validation results. Run M2, M3, M4 and M5 in order. Run each full script in one session so its temporary tables remain available.
4. Run the three bonus SQL scripts separately after M1. Bonus 4 grid 1 should show PASS and a modeled loss of ₹1,10,428.92. The proposed counts in grid 2 add up to 14 stores. Grid 3 contains all 32 city, fee and store-count combinations.

The source is India AI Open, Zippto Night Owl v1.1. ChatGPT assisted with coding, analysis, visualization, drafting and verification. The report describes specific corrections and the limits of the estimates.
