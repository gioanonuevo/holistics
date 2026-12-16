---
title: Attention dataset guide
dataset: attention
status: draft
last_reviewed: 2026-11-30
audience: analysts, report builders, AI agents
---

# Attention dataset guide

How to read and query the [Attention dataset](/datasets/attention.dataset.aml). It covers what a row is, how to
select a campaign, what each metric means, which benchmark to use in which table, and the known quirks of the data.

The short version for agents is the AI Skill
[attention_insights](/settings/ai/skills/attention_insights/skill.aml). This guide is the long version. When the
two disagree, the AML definitions win, then this guide.

## 1. What the data is

Each row of [attention_base](/models/attention_base.model.aml) is one **attention observation**: one person looking
at one ad play on one screen, with the number of seconds they looked (`attention_seconds`) and their estimated
gender and age group. The source is the warehouse table `data_pipeline.attention_seconds_v3`.

Rows that never reach the dataset:

- observations with no ad id or no attention seconds
- observations with age group `18 below` or `no info`

So every number in this dataset describes adults with a known age estimate who looked at an identified ad.

## 2. Selecting a campaign: the report filter

Almost every question starts with "for campaign X". The selection is one value called the **report filter**:

| Buy type | Value to use | Example |
|---|---|---|
| Direct | campaign id | `10605` |
| Programmatic | ad id | `101617` or `69d6b7f1dd289cab8bbe075a` |

Several values can be selected together (for example the ad ids that make up one programmatic campaign, or several
campaign ids). They are then **pooled**: one date window, one campaign average, one network benchmark.

The selection is set in **one place only**: the param `attention_base.report_filter`. Since 2026-11-27 (the
"single path" design) the model resolves that one value into everything else:

1. **Date window.** The data is clipped to the flight window of the selection (earliest start to latest end across
   the selected rows of `stg_campaigns`).
2. **`is_selected`.** True on rows whose own campaign id or ad id is one of the selected values. Every campaign-side
   metric counts only these rows.
3. **`is_in_scope`.** True on rows whose city and grouped ad length match a cell the selected ads were mapped to,
   whatever campaign the row belongs to. Every network-side metric counts only these rows.

Nothing else is needed: no extra filter, no condition, no join to a selection model.

| Set up | Result |
|---|---|
| Param set | Correct campaign and network numbers |
| Param empty | All data: every flight date, every row selected, every mapped cell in scope. A large scan and rarely what anyone means |
| A plain filter on `attention_base.campaign_id` or `ad_id` instead of the param | Not supported. It does not clip dates and it removes the network rows, so every benchmark is wrong |
| A filter on `is_selected` or `is_in_scope` | Do not add one. The metrics already apply them; filtering on `is_selected` removes the network rows |

On dashboards this is one control. See section 8.

Older material may mention `filter_model`, a `filter_model.report_filter in attention_base.report_filter`
condition, or a filter on `is_in_flight_range`. All three belonged to the previous design and are no longer used.

### Campaign id spaces

The attention campaign id (10605) is `raw_campaigns.id`. It is **not** `elev8_ads_flights.campaign_id`, which is a
different numbering. Flight and delivery facts for the same id live in the separate `vplus_delivery` dataset.

## 3. Reading the numbers

### Campaign side (the selection only)

| Metric | Label | How to read it |
|---|---|---|
| `campaign_datapoints` | Datapoints | Number of observations for the selection inside its window. Plain row count |
| `campaign_screens` | Screens (with attention) | Screens that recorded at least one observation. Not the number of active screens in the buy |
| `campaign_attention_seconds_sum` | Campaign Attention Seconds (Sum) | Total seconds. Sum / Datapoints gives an exact average at any grain, which is how extracts roll up |
| `attention_seconds_average` | Average Attention Seconds | Average for the current row of the table (per ad, city, gender and so on). The "attention" side of every comparison |
| `campaign_average_attention_seconds` | Campaign Average Attention Seconds | One number for the whole selection. Repeats on every row of a breakdown |
| `active_attention_datapoints` | Active Attention Datapoints | Observations of 2.5 seconds or longer |
| `active_attention_rate` | Active Attention | Share of observations of 2.5 seconds or longer |
| `selected_campaign_start_date`, `selected_campaign_end_date` | Selected Campaign Start / End Date | The window actually applied to the data |

### Network side (the benchmark)

The **network** is every observation, from any campaign, in the same city and grouped ad length cells the selected
ads were mapped to, inside the same date window (the rows flagged `is_in_scope`). It includes the selection's own
observations.

| Metric | Label | How to read it |
|---|---|---|
| `network_average_overall` | Network Average Attention Seconds (Overall) | One benchmark number for the whole selection. Use this at campaign level and in per-ad or per-city tables |
| `average_attention_seconds` | Network Average Attention Seconds | Network average that **follows the table grouping**. Despite the name it is not the campaign's average |
| `attention_events` | Network Attention Events | Number of network observations behind the benchmark. Zero means the benchmark is empty (section 6) |
| `network_average_by_gender`, `_by_age_group`, `_by_gender_age` | Network Average ... by Gender / Age Group / Gender and Age | Benchmark for the same demographic. Only meaningful when the table is grouped by exactly that demographic |

### Comparisons

All comparisons are `(attention - benchmark) / benchmark`, stored as a ratio and shown as a percentage.

| Metric | Compares the row against | Use it in |
|---|---|---|
| `attention_vs_campaign` | the whole selection | per-ad, per-city, per-demographic tables. Always 0% at campaign level |
| `attention_vs_network` | the overall network benchmark | campaign level, per-ad and per-city tables |
| `attention_vs_network_by_gender` | network average of the same gender | tables grouped by gender |
| `attention_vs_network_by_age_group` | network average of the same age group | tables grouped by age group |
| `attention_vs_network_by_gender_age` | network average of the same gender and age group | tables grouped by both |
| `attention_vs_gender_average` | the selection's own average for that gender | gender x age tables |
| `attention_vs_network_label` | text: Above Average, Below Average, Average | KPI tiles |
| `attention_vs_digital_dooh` | fixed 1.5 s Digital/DOOH benchmark | KPI tiles |
| `attention_vs_traditional_ooh` | fixed 1.75 s Traditional OOH benchmark | KPI tiles |

### Choosing the right benchmark

| Table grouped by | Attention column | Benchmark | Comparison |
|---|---|---|---|
| nothing (campaign level) | `campaign_average_attention_seconds` | `network_average_overall` | `attention_vs_network` |
| ad, city, property, date | `attention_seconds_average` | `network_average_overall` | `attention_vs_network`, `attention_vs_campaign` |
| gender | `attention_seconds_average` | `network_average_by_gender` | `attention_vs_network_by_gender` |
| age group | `attention_seconds_average` | `network_average_by_age_group` | `attention_vs_network_by_age_group` |
| gender and age group | `attention_seconds_average` | `network_average_by_gender_age` | `attention_vs_network_by_gender_age` |

Using a demographic benchmark in a table that is not grouped by that demographic gives a number that looks valid
and is not.

### Worked example: campaign 10605 by gender

Window Aug 12 to Oct 1 2026, Calgary, 15 second ads.

| Gender | Datapoints | Attention | Campaign average | Network by gender | vs network by gender | Network events | Active Attention |
|---|---|---|---|---|---|---|---|
| Men | 22,080 | 5.280 | 5.200 | 5.303 | -0.4% | 58,295 | 64.8% |
| Women | 10,076 | 5.024 | 5.200 | 5.081 | -1.1% | 26,745 | 63.1% |

Reading it: men looked for 5.28 s on average, slightly below the 5.30 s that men gave to comparable ads on the
network. The campaign average (5.200) repeats on both rows because it describes the whole campaign. Campaign
level totals for this campaign are 32,156 datapoints, 5.1997 s against an overall network average of 5.2332 s over
85,040 network observations.

## 4. Dimensions

All on `attention_base` unless noted.

| Field | Meaning | Notes |
|---|---|---|
| `attention_seconds` | Seconds the person looked | Source column `attention_seconds_true` |
| `exposure_category` | `Message Exposure` (2.5 s or longer) or `Brand Exposure` (shorter) | Basis of Active Attention |
| `atleast_1_sec`, `atleast_1_5_sec`, `atleast_2_sec` | Threshold flags, as text such as `>=1` and `<1` | Text, not true/false |
| `gender` | Estimated gender (`Men`, `Women`). Every observation gets one of the two | Use for attention averages and the by-gender benchmarks |
| `gender_pie` | `Men`, `Women` or `Not Confident` | Use for gender ratios and counts, excluding `Not Confident` (section 6) |
| `age_group`, `generation` | Estimated age bucket and generation | `18 below` and `no info` are already excluded |
| `ad_id` | Ad the person looked at | Text. Programmatic ids are long hex strings |
| `campaign_id` | Campaign of the observation | Do not filter on it to select a campaign (section 2) |
| `ads_type` | Content type of the ad from `stg_campaigns` | |
| `ad_length` | Ad length in seconds as recorded | |
| `ad_length_grouped` | Ad length bucket: 5-7 to 5, 8-12 to 10, 13-16 to 15, 17-22 to 20, 28-32 to 30, anything else unchanged | Part of the network scope |
| `city` | City of the property where the screen is | Empty when the property is outside Canada, a test property or deleted. Part of the network scope |
| `property_id` | Property **number** | Equals `properties.property_number`, not the warehouse `properties.id` |
| `device_id` | Screen MAC address | Joins to `screens.mac_address` |
| `start_at_utc`, `start_date_utc` | Observation time in UTC | The flight window is applied on the UTC date |
| `start_at_local`, `start_date_local` | Observation time in the property's province time zone | Use for time-of-day and daily trends shown to clients |
| `is_selected` | The row belongs to the selection | Applied inside the campaign metrics. Useful as a column when checking a result |
| `is_in_scope` | The row is in the network benchmark scope | Applied inside the network metrics. Useful as a column when checking a result |
| `is_in_flight_range` | Always true, because rows outside the window are already removed | No need to filter on it |
| `uuid`, `play_id` | Row and play identifiers | `uuid` is not unique (section 6) |

Joined models:

| Model | Reached through | Gives |
|---|---|---|
| [screens](/models/screens.model.aml) | `device_id` to MAC address | `screen_location` (Lobby or Elevator), `screen_name` |
| [properties](/models/properties.model.aml) | screens to property | province, FSA, property type, broad property type (Residential or Commercial), floors, coordinates |
| [creative_img](/models/creative_img.model.aml) | `ad_id` | creative thumbnail, media type, ad name |
| [creative_groups_lu](/models/creative_groups_lu.model.aml) | `ad_id` | client dashboard creative group |
| [ad_facts](/models/ad_facts.model.aml) | `ad_id` | ad name, type, run dates and progress |

These are lookups with one row per screen, property or ad, so they add attributes without multiplying
observations. `data_pipeline_raw_campaigns` is also in the dataset, unrelated to the rest, for finding a campaign
id from its name (section 6). The models `filter_model`, `network_scope_v2`, `campaign_network_scope_bridge_v2` and
`data_pipeline_stg_campaigns` are still in the project but are no longer part of this dataset.

## 5. Querying with AQL

This shape is verified against the dataset (it produced the example in section 3):

```
explore {
  dimensions {
    gender: attention_base.gender,
  }
  measures {
    datapoints: campaign_datapoints,
    attention: attention_seconds_average,
    campaign_average: campaign_average_attention_seconds,
    network_by_gender: network_average_by_gender,
    vs_network_by_gender: attention_vs_network_by_gender,
    network_events: attention_events,
  }
  params {
    attention_base.report_filter in ['10605'],
  }
}
```

Points that are easy to get wrong:

- The selection goes in a `params` block, not in `filters`. That is the only selection the query needs.
- Dimensions and measures are labelled (`gender: attention_base.gender`).
- Dataset metrics are referenced by bare name (`campaign_datapoints`), not `attention.campaign_datapoints`.
- For several values use `in ['10617', '10618', '10619']`. Campaign ids and ad ids can be mixed.
- Values are text, so quote them.
- Results come back 100 rows at a time through the MCP tools; the total row count is reported.

## 6. Nuances and known gaps

**Gender ratio and counts use `gender_pie`, not `gender`.** `gender` assigns every observation to Men or Women,
including those where the estimate is not confident. `gender_pie` keeps those apart as `Not Confident`. For a
gender split, pie, donut or count, group by `gender_pie` and exclude `Not Confident`. For campaign 10605:

| | Men | Women | Men share |
|---|---|---|---|
| `gender` | 22,080 | 10,076 | 69% |
| `gender_pie`, confident only | 7,704 | 5,207 | 60% |

About 60% of that campaign's observations are `Not Confident`, so the two splits differ a lot. Keep `gender` for
attention averages and the by-gender network benchmarks, which are defined on it. Averages grouped by
`gender_pie` are not comparable with those benchmarks.

**Flight names.** One campaign name can cover many flights (34 for SharkNinja Holiday Home). To tell them apart, add
`elev8_ads_flights.flight_name` to a query on `data_pipeline_raw_campaigns`; the two are joined on
`flight_number` = `raw_campaigns.id`. It covers all 2026 flights; older campaigns may have no flight name. Like the campaign
list, it is unrelated to `attention_base`.

**Finding a campaign by name.** The report filter takes ids only. Campaign names are in this dataset on
[data_pipeline_raw_campaigns](/models/data_pipeline_raw_campaigns.model.aml), whose `campaign_id` is the flight id
the report filter expects. `campaign_name` is free text typed by the team, usually agency, client, markets and
dates in one string. Search it with a contains match (`ilike '%name%'`), list the matching ids with type, status
and dates, and confirm which ones are meant before analysing. A search for one client can return several
campaigns, including old ones. There is no separate client field, and programmatic ads have no row there, so
those need ad ids.

That model is deliberately **not related** to `attention_base`. It is a lookup to query on its own, in a first
step; do not combine its fields with attention metrics in one query, and do not add a relationship to it (a join
on the selection is what inflated programmatic numbers before 2026-11-27).

**Three different date windows exist for one campaign.** The contractual flight (in `vplus_delivery`), the ad
windows in `stg_campaigns`, and the window this dataset applies, which is the earliest start to the latest end of
the selection. For 10605 these are Aug 12 to Sep 30, Aug 12 to Sep 8, and Aug 12 to Oct 1. State which one a report
shows.

**The window is one continuous range.** With several campaigns selected, gaps between non-contiguous flights are
included.

**Duplicate observations.** `attention_seconds_v3` contains repeated `uuid` values (about 8% for 10605: 32,156
rows, 29,662 distinct). Datapoints and averages count rows as they are, by decision, to match Looker.

**Empty network benchmark.** The network scope comes from the warehouse table `creative_city_mapping`. If a
campaign's ads are missing there, `attention_events` is 0 and every network metric is empty. This is an upstream
data gap, not a query error. Check `attention_events` before trusting a vs-network figure.

**Network scope is city paired with ad length.** A campaign with 15 s ads in Calgary and 10 s ads in Toronto is
compared against Calgary 15 s and Toronto 10 s, not against all four combinations. Looker used observed cities
crossed with all selected lengths, so mixed-length programmatic selections differ slightly from Looker.

**Small differences from Looker are explained.** Looker's network average double-counted some observations through
a demography join, and resolved cities through a screen lookup that is occasionally stale. Campaign averages match
Looker exactly; network averages differ in the third or fourth decimal.

**Programmatic numbers changed on 2026-11-27.** The previous design joined observations to the campaign tables on
ad id, which counted a programmatic observation once per matching row (up to 20 times). One seven-ad selection read
69,961 datapoints against 7,731 real ones. The single path design removed that join. Direct campaigns were never
affected and reproduce exactly; any programmatic figure produced before that date should be re-run.

**Property attributes come through screens.** Province, FSA and property type reach an observation through its
screen. A device missing from `screens` has no property attributes even though the observation has a property
number. `city` on `attention_base` does not depend on this.

**Small samples.** A row with few datapoints gives an unstable average. The deck pipeline requires at least 20
observations before naming a top demographic; apply a similar floor before calling a segment a winner.

**The fixed benchmarks are constants.** 1.5 s for Digital/DOOH and 1.75 s for Traditional OOH are hard-coded in the
metric definitions to match the Looker tiles.

**Screens means screens with attention.** `campaign_screens` counts screens that recorded an observation. Delivery
facts such as booked or served impressions and active screens are in `vplus_delivery`, not here.

## 7. Validation baseline

Use these to confirm nothing has drifted after a change.

| Selection | Check | Value |
|---|---|---|
| 10605 (Direct) | Datapoints | 32,156 |
| 10605 | Campaign average | 5.199657 |
| 10605 | Network average (overall) | 5.233177 |
| 10605 | Network observations | 85,040 |
| 10605 | Screens with attention | 21 |
| 10617 + 10618 + 10619 (Direct) | Datapoints, campaign average | 56,638, 5.56043 |
| 10617 + 10618 + 10619 | Network average, observations | 5.25877 over 685,143 |
| Seven programmatic ads (listed in the handover note, section 13) | Datapoints, campaign average | 7,731, 5.23482 |
| Seven programmatic ads | Network average, observations | 4.90087 over 335,604 |

## 8. Using it on dashboards

- One control per dashboard selects the campaign. It feeds the param `attention_base.report_filter` and accepts
  several values.
- Blocks need nothing else: no `conditions`, no filter on `is_in_flight_range`. An empty control means all data.
- One control can drive both this dataset and `vplus_delivery` through a custom mapping, as
  [core_dashboard](/dashboards/core_dashboard.page.aml) does.
- Previewing a single block from the CLI ignores dashboard controls, so check control behaviour in the UI.

## 9. Maintaining this guide

- Definitions live in the AML files. Change the metric first, then this guide, then the skill if a rule changed.
- Engineering history, Looker reconciliation detail and open decisions are in `notes/HANDOVER_attention_dataset.md`.
- Re-run the section 5 query after any change to the models or relationships and compare with section 7.
