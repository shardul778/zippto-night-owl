# Zippto Night Owl | Free delivery experiment

**Decision** — Keep the standard fee as the default. Free delivery increased night orders by 14.85%, but contribution before fixed store costs fell by ₹12.48 per assigned customer over eight weeks. The extra orders did not cover the lost fees. A targeted offer would need a new test.

**Scope** — 28 September to 22 November 2026, midnight to before 4 AM IST. The experiment tests waiving the fee. Both groups could order at night, so this comparison cannot establish the effect of launching night delivery itself.

## Who was compared?

| Group | Assigned | Night buyers | No night purchase | Night orders | Fee per order |
|---|---:|---:|---:|---:|---:|
| Control | 20,902 | 4,426 | 16,476 | 13,589 | ₹25 |
| Free delivery | 21,098 | 4,542 | 16,556 | 15,754 | ₹0 |

Every assigned customer stays in the analysis, even if they never ordered. This preserves the original group comparison. The observed fees matched assignment on all 29,343 delivered night orders.

## Were the groups comparable?

- **Assignment** — There were 42,000 unique assignments on the launch date. The 50.23% free share is consistent with an intended 50/50 split (two-sided normal approximation, p = 0.339). This check cannot prove the assignment mechanism was random.
- **City and prior activity** — Each city's share differed by less than 0.5 percentage points between arms. Before launch, average orders were 3.408 for free versus 3.414 for control. GMV per user was ₹1,961.78 versus ₹1,972.91. Neither difference was statistically clear.
- **Small imbalance** — Free-group accounts averaged 2.95 days younger (p = 0.009). That is just 0.026 standard deviations. Reweighting both groups to the same city and 90-day account-age mix gave +0.09696 orders and −₹12.48 before fixed costs per user. The conclusion stayed the same.

## What changed?

Differences are free delivery minus control, calculated before rounding. Each interval covers the difference. A percentage point is the gap between two percentages.

| Night outcome | Control | Free delivery | Difference | 95% interval | Two-sided p |
|---|---:|---:|---:|---:|---:|
| Conversion, at least one order | 21.18% | 21.53% | +0.35 points | −0.43 to +1.14 points | 0.377 |
| Orders per assigned user | 0.6501 | 0.7467 | +0.0966 | +0.0670 to +0.1262 | <0.001 |
| Average order value | ₹474.54 | ₹475.54 | +₹0.99 | −₹4.21 to +₹6.19 | 0.708 |
| Contribution per user before fixed costs | ₹40.30 | ₹27.82 | −₹12.48 | −₹14.16 to −₹10.80 | <0.001 |
| Allocated contribution per user | −₹5.41 | −₹24.58 | −₹19.17 | −₹20.50 to −₹17.84 | <0.001 |
| Allocated contribution per order | −₹8.31 | −₹32.91 | −₹24.60 | −₹26.17 to −₹23.03 | <0.001 |

**Frequency** rose by 14.85% relative to control (95% interval +10.09% to +19.83%). That is about 97 additional orders per 1,000 assigned users. Conversion and order value intervals include zero, so the data do not establish a change in either.

**Money** follows the M2 cost sheet. Start with 22% of gross merchandise value after discounts, add fees, and deduct rider and packaging costs. This is the most useful comparison for changing fees while store operations stay fixed. Allocated figures also deduct the store-night cost shared across orders. They are accounting comparisons, conditional on that allocation. They do not measure extra fixed costs caused by the offer. The main calculation uses the literal cost sheet, with refund sensitivity reported separately in M2.

## Did the effect fade?

| Week | Start | Control orders/user | Free orders/user | Relative lift |
|---|---|---:|---:|---:|
| 1 | 28 Sep | 0.07937 | 0.10840 | +36.57% |
| 2 | 5 Oct | 0.07889 | 0.10034 | +27.19% |
| 3 | 12 Oct | 0.08511 | 0.09536 | +12.05% |
| 4 | 19 Oct | 0.07904 | 0.09044 | +14.42% |
| 5 | 26 Oct | 0.08014 | 0.08830 | +10.19% |
| 6 | 2 Nov | 0.08148 | 0.09167 | +12.51% |
| 7 | 9 Nov | 0.08186 | 0.08797 | +7.47% |
| 8 | 16 Nov | 0.08425 | 0.08423 | −0.03% |

The weekly gap was **+0.02524** orders per assigned customer in weeks 1–2 and **+0.00304** in weeks 7–8. The gap shrank by 0.02219 orders per week (late minus early 95% interval −0.02789 to −0.01650, p < 0.001). Week 8 was effectively even. The pattern is consistent with a fading novelty effect. Eight weeks cannot establish a lasting habit or explain why the effect faded.

## How to explain the test

1. Customers were assigned to groups. Counting their orders as independent observations would give frequent shoppers too much influence on uncertainty.
2. For conversion, compare the share of assigned users who bought at least once. For frequency and contribution per user, compare group averages including zeros. For AOV and margin per order, divide group totals by group orders. A user with zero orders contributes no order value to that ratio.
3. For a difference of means, the standard error is the square root of the sum of the two group variances divided by their respective group sizes. A 95% interval is the difference plus or minus 1.96 standard errors. For per-order ratios, the delta method uses each customer's total minus the group ratio times their order count, scaled by mean orders. This accounts for multiple orders by the same person. Relative lift uses a log-ratio interval.
4. For novelty, calculate each person's late weekly average minus their early weekly average, then compare those changes across groups. This keeps the two periods paired within a customer.
5. Tests are two-sided, large-sample and unadjusted for multiple comparisons. The time-window check is exploratory. Weekly intervals are pointwise. Shared stores and delivery capacity may create spillovers. The data cover night outcomes only in this comparison. Daytime effects and longer-term retention could change the business decision.

## Reproduce the numbers

Run the companion SQL file in a single MySQL 8 session after M1 and M2. Grids 1–4 cover assignment and balance. Grids 5–6 show effects and lift. Grids 7–8 test the weekly pattern. Grid 9 checks the imbalance. Grid 10 contains 15 data checks. PASS means the input or calculation reconciles, independent of whether the business effect is statistically significant.

For an optional Excel check, paste a z-score from the SQL results in A1 and use `=2*NORM.S.DIST(-ABS(A1),TRUE)`. A small p-value means a result this extreme would be unusual if there were no effect, under the test assumptions.

Source — Zippto Night Owl v1.1 orders, assignments, customers and cost files, using the M1 cleaned orders and M2 order economics.
