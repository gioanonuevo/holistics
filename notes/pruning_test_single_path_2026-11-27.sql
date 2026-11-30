-- Partition pruning test for the SINGLE-PATH attention_base (2026-11-27).
-- Model: models/attention_base.model.aml in the WSL clone. The param report_filter is rendered here as
-- literal IN lists exactly where Holistics renders its {% filter(report_filter) %} blocks (three places:
-- selected_ads, is_selected, flight_dates). Everything else is the model SQL verbatim, with table names
-- qualified for the console.
--
-- HOW TO READ IT: run each statement, then read "Bytes processed" in the finished job's Job information
-- panel. Do NOT trust the dry-run estimate: BigQuery's estimator only accounts for constant filters (B),
-- pruning driven by a join or subquery (A1, A2) happens at execution time and only shows in the executed
-- job's bytes.
--
-- PASS = A1 reads about the same bytes as B (the literal window) and far fewer than C (the full scan).
-- Reference 2026-11-16 on the previous model shape: join ~1 GB, literal ~1 GB, full scan 18.5 GB.
-- The flight_dates join is unchanged in the new model, so A1 should land on the same ~1 GB; the two new
-- CTEs (selected_ads, scope_cells) read stg_campaigns and creative_city_mapping only (a few MB).
--
-- The row counts also check correctness against the dataset: for 10605 (A1) expect
--   selected_rows = 32,156 (Datapoints) and scope_rows = 85,040 (Network Attention Events);
-- for the seven Programmatic ads (A2) expect selected_rows = 7,731 and scope_rows = 335,604
-- (the old model reported 69,961 datapoints for the same seven ads because of the stg_campaigns fan-out).

-- ---------------------------------------------------------------------------
-- A1. The new attention_base SQL for campaign 10605 (Direct).
-- ---------------------------------------------------------------------------
SELECT
  COUNT(*)              AS rows_in_window,
  COUNTIF(is_selected)  AS selected_rows,
  COUNTIF(is_in_scope)  AS scope_rows,
  MIN(selected_flight_start_date) AS flight_start,
  MAX(selected_flight_end_date)   AS flight_end
FROM (
WITH selected_ads AS (
      -- every ad of the selection: all ads of a selected campaign id, plus any ad id selected directly
      SELECT DISTINCT ad_id
      FROM `tech-data-warehouse.data_pipeline.stg_campaigns`
      WHERE ad_id IS NOT NULL
        AND (
          (CAST(campaign_id AS STRING)) IN ('10605')
          OR (ad_id) IN ('10605')
        )
    ),
    scope_cells AS (
      -- network scope: the (city, grouped ad length) cells the selected ads were mapped to, any campaign.
      -- DISTINCT, so the join below can never multiply a row.
      SELECT DISTINCT
        mapping.city,
        CASE
          WHEN campaigns.ad_length BETWEEN 5 AND 7 THEN 5
          WHEN campaigns.ad_length BETWEEN 8 AND 12 THEN 10
          WHEN campaigns.ad_length BETWEEN 13 AND 16 THEN 15
          WHEN campaigns.ad_length BETWEEN 17 AND 22 THEN 20
          WHEN campaigns.ad_length BETWEEN 28 AND 32 THEN 30
          ELSE campaigns.ad_length
        END AS ad_length_grouped
      FROM `tech-data-warehouse.data_pipeline.stg_campaigns` AS campaigns
      INNER JOIN `tech-data-warehouse.data_pipeline.creative_city_mapping` AS mapping
        -- null-safe: Programmatic rows carry a null campaign_id on both sides
        ON COALESCE(CAST(campaigns.campaign_id AS STRING), '') = COALESCE(CAST(mapping.campaign_id AS STRING), '')
       AND campaigns.ad_id = mapping.ad_id
      WHERE campaigns.ad_id IN (SELECT ad_id FROM selected_ads)
        AND mapping.city IS NOT NULL
    ),
    base AS (
    SELECT
          uuid,
          start_at_utc,
          device_id,
          property_id,
          campaign_id,
          attention.ad_id,
          attention_seconds_true as attention_seconds,
          ad_length,
          play_id,
          gender,
          gender_pie,
          age_group,
          generation,
          case
          when attention_seconds_true >= 2.5 then 'Message Exposure'
          when attention_seconds_true < 2.5 then 'Brand Exposure'
          else ''
          end as exposure_category,
          DATE(attention.start_at_utc) as start_date_utc,
          CASE
        -- Atlantic Time (Includes DST)
        WHEN region_short IN ('NS', 'NB', 'PE', 'Nova Scotia', 'New Brunswick', 'Prince Edward Island')
            THEN DATETIME(attention.start_at_utc, 'America/Halifax')
        -- Newfoundland Time (Handles the unique 30-min offset + DST)
        WHEN region_short IN ('NL', 'Newfoundland and Labrador')
            THEN DATETIME(attention.start_at_utc, 'America/St_Johns')
        -- Eastern Time (Toronto/Montreal)
        WHEN region_short IN ('ON', 'QC', 'Ontario', 'Quebec')
            THEN DATETIME(attention.start_at_utc, 'America/Toronto')
        -- Central Time (Winnipeg)
        WHEN region_short IN ('MB', 'Manitoba')
            THEN DATETIME(attention.start_at_utc, 'America/Winnipeg')
        -- Saskatchewan (Correctly stays on CST year-round)
        WHEN region_short IN ('SK', 'Saskatchewan')
            THEN DATETIME(attention.start_at_utc, 'America/Regina')
        -- Mountain Time (Edmonton/Calgary)
        WHEN region_short IN ('AB', 'NT', 'Alberta', 'Northwest Territories')
            THEN DATETIME(attention.start_at_utc, 'America/Edmonton')
        -- Pacific Time (Vancouver)
        WHEN region_short IN ('BC', 'YT', 'British Columbia', 'Yukon')
            THEN DATETIME(attention.start_at_utc, 'America/Vancouver')
        ELSE DATETIME(attention.start_at_utc, 'UTC')
          END as start_at_local,
          CASE
        -- Atlantic Time (Includes DST)
        WHEN region_short IN ('NS', 'NB', 'PE', 'Nova Scotia', 'New Brunswick', 'Prince Edward Island')
            THEN DATE(attention.start_at_utc, 'America/Halifax')
        -- Newfoundland Time (Handles the unique 30-min offset + DST)
        WHEN region_short IN ('NL', 'Newfoundland and Labrador')
            THEN DATE(attention.start_at_utc, 'America/St_Johns')
        -- Eastern Time (Toronto/Montreal)
        WHEN region_short IN ('ON', 'QC', 'Ontario', 'Quebec')
            THEN DATE(attention.start_at_utc, 'America/Toronto')
        -- Central Time (Winnipeg)
        WHEN region_short IN ('MB', 'Manitoba')
            THEN DATE(attention.start_at_utc, 'America/Winnipeg')
        -- Saskatchewan (Correctly stays on CST year-round)
        WHEN region_short IN ('SK', 'Saskatchewan')
            THEN DATE(attention.start_at_utc, 'America/Regina')
        -- Mountain Time (Edmonton/Calgary)
        WHEN region_short IN ('AB', 'NT', 'Alberta', 'Northwest Territories')
            THEN DATE(attention.start_at_utc, 'America/Edmonton')
        -- Pacific Time (Vancouver)
        WHEN region_short IN ('BC', 'YT', 'British Columbia', 'Yukon')
            THEN DATE(attention.start_at_utc, 'America/Vancouver')
        ELSE DATE(attention.start_at_utc, 'UTC')
          END as start_date_local,
          --attention.ad_length as ad_length,
          case
          when ad_length between 5 and 7 then 5
          when ad_length between 8 and 12 then 10
          when ad_length between 13 and 16 then 15
          when ad_length between 17 and 22 then 20
          when ad_length between 28 and 32 then 30
          else ad_length
          end as ad_length_grouped,
          case
          when attention_seconds_true >= 1 then '>=1'
          when attention_seconds_true < 1 then '<1'
          else ''
          end as atleast_1_sec,
          case
          when attention_seconds_true >= 1.5 then '>=1.5'
          when attention_seconds_true < 1.5 then '<1.5'
          else ''
          end as atleast_1_5_sec,
          case
          when attention_seconds_true >= 2 then '>=2'
          when attention_seconds_true < 2 then '<2'
          else ''
          end as atleast_2_sec,
          ads_type,
          city,
          flight_dates.dates IS NOT NULL as is_in_flight_range,
          flight_dates.minimum_flight_date as selected_flight_start_date,
          flight_dates.maximum_flight_date as selected_flight_end_date,
          -- campaign side: the row's own ids against the selection (no join, no fan-out)
          COALESCE(
            (CAST(attention.campaign_id AS STRING)) IN ('10605')
            OR (attention.ad_id) IN ('10605')
          , FALSE) as is_selected
          FROM
          `tech-data-warehouse.data_pipeline.attention_seconds_v3` attention
          -- Flight date clipping applied directly on the partitioned scan. The report_filter
          -- param matches stg_campaigns rows by campaign id (Direct) or ad id (Programmatic);
          -- their min/max flight window is expanded to one row per date. Keep this join as it is:
          -- it is what lets BigQuery prune partitions.
          INNER JOIN (
            SELECT
              dates,
              minimum_flight_date,
              maximum_flight_date
            FROM (
              SELECT
                MIN(DATE(start_at)) AS minimum_flight_date,
                MAX(DATE(end_at)) AS maximum_flight_date
              FROM (
                select campaign_id as report_filter, campaign_id, ad_id, start_at, end_at
                from `tech-data-warehouse.data_pipeline.stg_campaigns` where campaign_id is not null
                union all
                select ad_id as report_filter, campaign_id, ad_id, start_at, end_at
                from `tech-data-warehouse.data_pipeline.stg_campaigns` where ad_id is not null
              ) AS report_options
              WHERE (report_filter) IN ('10605')
            ) AS flight_date_bounds,
              UNNEST(GENERATE_DATE_ARRAY(minimum_flight_date, maximum_flight_date)) AS dates
          ) AS flight_dates
          ON DATE(attention.start_at_utc) = flight_dates.dates
          -- attention.property_id is the property NUMBER, not properties.id (Looker: property_number as id).
          -- Same property filters as the Looker views: Canadian, non-test, not deleted.
          LEFT JOIN (
            select * from `tech-data-warehouse.data_pipeline.properties`
            where country = 'Canada' and test = false and is_deleted = false
          ) properties
          ON attention.property_id = properties.property_number
          LEFT JOIN (
          select
          distinct
          ad_id,
          content_type as ads_type from `tech-data-warehouse.data_pipeline.stg_campaigns`
          where content_type is not null
          ) content_type
          ON attention.ad_id = content_type.ad_id
          WHERE attention.ad_id IS NOT NULL and attention_seconds_true is NOT NULL and age_group not in ('18 below','no info')
    )
    -- network side: one DISTINCT cell per (city, grouped ad length), so this LEFT JOIN is 1:1
    SELECT
      base.*,
      scope_cells.city IS NOT NULL as is_in_scope
    FROM base
    LEFT JOIN scope_cells
      ON base.city = scope_cells.city
     AND base.ad_length_grouped = scope_cells.ad_length_grouped
) AS attention_base;

-- ---------------------------------------------------------------------------
-- A2. The same SQL for the seven Programmatic ad ids (ad-id selection; window Oct 20 - Nov 26 2026).
-- ---------------------------------------------------------------------------
SELECT
  COUNT(*)              AS rows_in_window,
  COUNTIF(is_selected)  AS selected_rows,
  COUNTIF(is_in_scope)  AS scope_rows,
  MIN(selected_flight_start_date) AS flight_start,
  MAX(selected_flight_end_date)   AS flight_end
FROM (
WITH selected_ads AS (
      -- every ad of the selection: all ads of a selected campaign id, plus any ad id selected directly
      SELECT DISTINCT ad_id
      FROM `tech-data-warehouse.data_pipeline.stg_campaigns`
      WHERE ad_id IS NOT NULL
        AND (
          (CAST(campaign_id AS STRING)) IN ('11ceda44-c8df-4b26-b0d1-61fb1baf1bb0', '387facfb-fdc9-4f90-be08-78b7ec106e92', 'f851e31d-3906-4d19-a602-003c9d60e774', '112d2d73-8afd-44b8-94d8-2e32b04be356', '7fb2b5c5-1311-4c09-b077-2c3ab2dc1cf3', '54a9ca56-70a6-47ac-a738-c659b67187f2', '286b3019-5351-4856-87d1-a874d7a0de99')
          OR (ad_id) IN ('11ceda44-c8df-4b26-b0d1-61fb1baf1bb0', '387facfb-fdc9-4f90-be08-78b7ec106e92', 'f851e31d-3906-4d19-a602-003c9d60e774', '112d2d73-8afd-44b8-94d8-2e32b04be356', '7fb2b5c5-1311-4c09-b077-2c3ab2dc1cf3', '54a9ca56-70a6-47ac-a738-c659b67187f2', '286b3019-5351-4856-87d1-a874d7a0de99')
        )
    ),
    scope_cells AS (
      -- network scope: the (city, grouped ad length) cells the selected ads were mapped to, any campaign.
      -- DISTINCT, so the join below can never multiply a row.
      SELECT DISTINCT
        mapping.city,
        CASE
          WHEN campaigns.ad_length BETWEEN 5 AND 7 THEN 5
          WHEN campaigns.ad_length BETWEEN 8 AND 12 THEN 10
          WHEN campaigns.ad_length BETWEEN 13 AND 16 THEN 15
          WHEN campaigns.ad_length BETWEEN 17 AND 22 THEN 20
          WHEN campaigns.ad_length BETWEEN 28 AND 32 THEN 30
          ELSE campaigns.ad_length
        END AS ad_length_grouped
      FROM `tech-data-warehouse.data_pipeline.stg_campaigns` AS campaigns
      INNER JOIN `tech-data-warehouse.data_pipeline.creative_city_mapping` AS mapping
        -- null-safe: Programmatic rows carry a null campaign_id on both sides
        ON COALESCE(CAST(campaigns.campaign_id AS STRING), '') = COALESCE(CAST(mapping.campaign_id AS STRING), '')
       AND campaigns.ad_id = mapping.ad_id
      WHERE campaigns.ad_id IN (SELECT ad_id FROM selected_ads)
        AND mapping.city IS NOT NULL
    ),
    base AS (
    SELECT
          uuid,
          start_at_utc,
          device_id,
          property_id,
          campaign_id,
          attention.ad_id,
          attention_seconds_true as attention_seconds,
          ad_length,
          play_id,
          gender,
          gender_pie,
          age_group,
          generation,
          case
          when attention_seconds_true >= 2.5 then 'Message Exposure'
          when attention_seconds_true < 2.5 then 'Brand Exposure'
          else ''
          end as exposure_category,
          DATE(attention.start_at_utc) as start_date_utc,
          CASE
        -- Atlantic Time (Includes DST)
        WHEN region_short IN ('NS', 'NB', 'PE', 'Nova Scotia', 'New Brunswick', 'Prince Edward Island')
            THEN DATETIME(attention.start_at_utc, 'America/Halifax')
        -- Newfoundland Time (Handles the unique 30-min offset + DST)
        WHEN region_short IN ('NL', 'Newfoundland and Labrador')
            THEN DATETIME(attention.start_at_utc, 'America/St_Johns')
        -- Eastern Time (Toronto/Montreal)
        WHEN region_short IN ('ON', 'QC', 'Ontario', 'Quebec')
            THEN DATETIME(attention.start_at_utc, 'America/Toronto')
        -- Central Time (Winnipeg)
        WHEN region_short IN ('MB', 'Manitoba')
            THEN DATETIME(attention.start_at_utc, 'America/Winnipeg')
        -- Saskatchewan (Correctly stays on CST year-round)
        WHEN region_short IN ('SK', 'Saskatchewan')
            THEN DATETIME(attention.start_at_utc, 'America/Regina')
        -- Mountain Time (Edmonton/Calgary)
        WHEN region_short IN ('AB', 'NT', 'Alberta', 'Northwest Territories')
            THEN DATETIME(attention.start_at_utc, 'America/Edmonton')
        -- Pacific Time (Vancouver)
        WHEN region_short IN ('BC', 'YT', 'British Columbia', 'Yukon')
            THEN DATETIME(attention.start_at_utc, 'America/Vancouver')
        ELSE DATETIME(attention.start_at_utc, 'UTC')
          END as start_at_local,
          CASE
        -- Atlantic Time (Includes DST)
        WHEN region_short IN ('NS', 'NB', 'PE', 'Nova Scotia', 'New Brunswick', 'Prince Edward Island')
            THEN DATE(attention.start_at_utc, 'America/Halifax')
        -- Newfoundland Time (Handles the unique 30-min offset + DST)
        WHEN region_short IN ('NL', 'Newfoundland and Labrador')
            THEN DATE(attention.start_at_utc, 'America/St_Johns')
        -- Eastern Time (Toronto/Montreal)
        WHEN region_short IN ('ON', 'QC', 'Ontario', 'Quebec')
            THEN DATE(attention.start_at_utc, 'America/Toronto')
        -- Central Time (Winnipeg)
        WHEN region_short IN ('MB', 'Manitoba')
            THEN DATE(attention.start_at_utc, 'America/Winnipeg')
        -- Saskatchewan (Correctly stays on CST year-round)
        WHEN region_short IN ('SK', 'Saskatchewan')
            THEN DATE(attention.start_at_utc, 'America/Regina')
        -- Mountain Time (Edmonton/Calgary)
        WHEN region_short IN ('AB', 'NT', 'Alberta', 'Northwest Territories')
            THEN DATE(attention.start_at_utc, 'America/Edmonton')
        -- Pacific Time (Vancouver)
        WHEN region_short IN ('BC', 'YT', 'British Columbia', 'Yukon')
            THEN DATE(attention.start_at_utc, 'America/Vancouver')
        ELSE DATE(attention.start_at_utc, 'UTC')
          END as start_date_local,
          --attention.ad_length as ad_length,
          case
          when ad_length between 5 and 7 then 5
          when ad_length between 8 and 12 then 10
          when ad_length between 13 and 16 then 15
          when ad_length between 17 and 22 then 20
          when ad_length between 28 and 32 then 30
          else ad_length
          end as ad_length_grouped,
          case
          when attention_seconds_true >= 1 then '>=1'
          when attention_seconds_true < 1 then '<1'
          else ''
          end as atleast_1_sec,
          case
          when attention_seconds_true >= 1.5 then '>=1.5'
          when attention_seconds_true < 1.5 then '<1.5'
          else ''
          end as atleast_1_5_sec,
          case
          when attention_seconds_true >= 2 then '>=2'
          when attention_seconds_true < 2 then '<2'
          else ''
          end as atleast_2_sec,
          ads_type,
          city,
          flight_dates.dates IS NOT NULL as is_in_flight_range,
          flight_dates.minimum_flight_date as selected_flight_start_date,
          flight_dates.maximum_flight_date as selected_flight_end_date,
          -- campaign side: the row's own ids against the selection (no join, no fan-out)
          COALESCE(
            (CAST(attention.campaign_id AS STRING)) IN ('11ceda44-c8df-4b26-b0d1-61fb1baf1bb0', '387facfb-fdc9-4f90-be08-78b7ec106e92', 'f851e31d-3906-4d19-a602-003c9d60e774', '112d2d73-8afd-44b8-94d8-2e32b04be356', '7fb2b5c5-1311-4c09-b077-2c3ab2dc1cf3', '54a9ca56-70a6-47ac-a738-c659b67187f2', '286b3019-5351-4856-87d1-a874d7a0de99')
            OR (attention.ad_id) IN ('11ceda44-c8df-4b26-b0d1-61fb1baf1bb0', '387facfb-fdc9-4f90-be08-78b7ec106e92', 'f851e31d-3906-4d19-a602-003c9d60e774', '112d2d73-8afd-44b8-94d8-2e32b04be356', '7fb2b5c5-1311-4c09-b077-2c3ab2dc1cf3', '54a9ca56-70a6-47ac-a738-c659b67187f2', '286b3019-5351-4856-87d1-a874d7a0de99')
          , FALSE) as is_selected
          FROM
          `tech-data-warehouse.data_pipeline.attention_seconds_v3` attention
          -- Flight date clipping applied directly on the partitioned scan. The report_filter
          -- param matches stg_campaigns rows by campaign id (Direct) or ad id (Programmatic);
          -- their min/max flight window is expanded to one row per date. Keep this join as it is:
          -- it is what lets BigQuery prune partitions.
          INNER JOIN (
            SELECT
              dates,
              minimum_flight_date,
              maximum_flight_date
            FROM (
              SELECT
                MIN(DATE(start_at)) AS minimum_flight_date,
                MAX(DATE(end_at)) AS maximum_flight_date
              FROM (
                select campaign_id as report_filter, campaign_id, ad_id, start_at, end_at
                from `tech-data-warehouse.data_pipeline.stg_campaigns` where campaign_id is not null
                union all
                select ad_id as report_filter, campaign_id, ad_id, start_at, end_at
                from `tech-data-warehouse.data_pipeline.stg_campaigns` where ad_id is not null
              ) AS report_options
              WHERE (report_filter) IN ('11ceda44-c8df-4b26-b0d1-61fb1baf1bb0', '387facfb-fdc9-4f90-be08-78b7ec106e92', 'f851e31d-3906-4d19-a602-003c9d60e774', '112d2d73-8afd-44b8-94d8-2e32b04be356', '7fb2b5c5-1311-4c09-b077-2c3ab2dc1cf3', '54a9ca56-70a6-47ac-a738-c659b67187f2', '286b3019-5351-4856-87d1-a874d7a0de99')
            ) AS flight_date_bounds,
              UNNEST(GENERATE_DATE_ARRAY(minimum_flight_date, maximum_flight_date)) AS dates
          ) AS flight_dates
          ON DATE(attention.start_at_utc) = flight_dates.dates
          -- attention.property_id is the property NUMBER, not properties.id (Looker: property_number as id).
          -- Same property filters as the Looker views: Canadian, non-test, not deleted.
          LEFT JOIN (
            select * from `tech-data-warehouse.data_pipeline.properties`
            where country = 'Canada' and test = false and is_deleted = false
          ) properties
          ON attention.property_id = properties.property_number
          LEFT JOIN (
          select
          distinct
          ad_id,
          content_type as ads_type from `tech-data-warehouse.data_pipeline.stg_campaigns`
          where content_type is not null
          ) content_type
          ON attention.ad_id = content_type.ad_id
          WHERE attention.ad_id IS NOT NULL and attention_seconds_true is NOT NULL and age_group not in ('18 below','no info')
    )
    -- network side: one DISTINCT cell per (city, grouped ad length), so this LEFT JOIN is 1:1
    SELECT
      base.*,
      scope_cells.city IS NOT NULL as is_in_scope
    FROM base
    LEFT JOIN scope_cells
      ON base.city = scope_cells.city
     AND base.ad_length_grouped = scope_cells.ad_length_grouped
) AS attention_base;

-- ---------------------------------------------------------------------------
-- B. Literal baseline for 10605's window (Aug 12 - Oct 1 2026): the bytes a correctly pruned scan costs.
-- ---------------------------------------------------------------------------
SELECT COUNT(*) AS events
FROM `tech-data-warehouse.data_pipeline.attention_seconds_v3` AS attention
WHERE attention.start_at_utc >= TIMESTAMP '2026-08-12'
  AND attention.start_at_utc <  TIMESTAMP '2026-10-02'
  AND attention.ad_id IS NOT NULL
  AND attention.attention_seconds_true IS NOT NULL;

-- ---------------------------------------------------------------------------
-- C. Full-scan reference: no date filter at all (18.5 GB on 2026-11-16).
-- ---------------------------------------------------------------------------
SELECT COUNT(*) AS events
FROM `tech-data-warehouse.data_pipeline.attention_seconds_v3` AS attention
WHERE attention.ad_id IS NOT NULL
  AND attention.attention_seconds_true IS NOT NULL;
