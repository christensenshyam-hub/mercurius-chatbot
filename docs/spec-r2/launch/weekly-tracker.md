# Weekly download tracker (acquisition only)

Goal (spec §1, §10): from **114** downloads to **1,000** by **2027-10-15**, i.e. **886 more**.
From Friday **2026-12-18** that is 301 days = exactly **43 weeks** (the last week ends 2027-10-14),
so **886 / 43 ≈ 20.6 ≈ 21 a week**. `weekly-tracker.csv` spreads 886 over the 43 weeks with whole
numbers (26 weeks of 21, 17 of 20; cumulative = round(886 × week / 43)), so week 43 lands exactly on
886 new / 1,000 total. The actual columns are blank on purpose.

This is acquisition. It says nothing about learning: keep it apart from the pilot metrics
(`pilot-plan.md`).

## Fill it in every week (same day, same report)

| Column | Source |
|---|---|
| `actual_first_time_downloads` | App Store Connect → Analytics → the same first-time-downloads metric the 114 came from, for that week's dates |
| `actual_total_cumulative` | 114 + the sum of `actual_first_time_downloads` so far (or the report's running total, if it is the same definition) |
| `gap_vs_target` | `actual_total_cumulative − target_total_cumulative` |
| `impressions`, `product_page_views` | App Store Connect → Analytics, same week |
| `campaign_notes` | which posts / demos ran (campaign tokens from `campaign-links.md`) |

## Before week 1: confirm the 114

Write down exactly which App Store Connect report and filters produced 114 (for example App
Analytics "First-Time Downloads" vs Sales and Trends "Units"; whether the Mac platform of the same
universal-purchase record, redownloads, TestFlight installs or a date range were included). Use the
same report and filters every week. If the 114 used a different definition, restate the baseline in
the new definition and recalculate (below) rather than mixing them.

## Recalculate when the launch date or baseline changes

```
weeks_left   = days from the new start date to 2027-10-15, divided by 7
needed       = 1000 − current total downloads (same definition)
weekly_target = needed / weeks_left        (round; spread the remainder like the CSV)
```

Example: if the R2 release goes live on 2027-02-01 with 160 total downloads, weeks_left = 256 / 7 ≈
36.6, needed = 840, weekly target ≈ 23. Regenerate the CSV the same way (one row per week from the new
start; cumulative = round(needed × k / weeks_left)).

## Reading it

- Report counts, not rates, while numbers are small; a week of 5 or 40 is noise until several weeks
  agree.
- Attribute a jump only when a campaign token (`campaign-links.md`) shows it; otherwise "unknown".
- Never present a target as achieved or a miss as a product failure: the learning question is
  answered by the pilot, not by downloads.
