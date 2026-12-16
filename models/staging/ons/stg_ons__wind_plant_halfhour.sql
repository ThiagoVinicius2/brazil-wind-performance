{{ config(materialized='table') }}

-- One wind plant, one 30-minute interval.
-- Stored as a table (other staging models are views): it has ~36M rows and a deduplication
-- step, and as a view every test re-ran that step, which needed more than 8 GB of memory.
-- Power columns (_mw) are the average power over the interval: energy in MWh = value * 0.5.

with source as (

    select * from {{ source('ons', 'wind_plant_halfhour') }}

),

renamed as (

    select
        -- keys
        trim(ceg)                                   as plant_ceg,
        din_instante                                as interval_start_at,

        -- plant and where it sits
        trim(id_ons)                                as plant_ons_id,
        trim(nom_usina)                             as plant_name,
        -- 11 standalone plants belong to no complex. ONS still lists them in the complex
        -- dataset, under their own plant code, so we use that code as their complex.
        coalesce(trim(id_ons_conjuntousina), trim(id_ons)) as complex_ons_id,
        coalesce(trim(nom_conjuntousina), trim(nom_usina)) as complex_name,
        id_ons_conjuntousina is null                as is_standalone_plant,
        trim(id_subsistema)                         as subsystem_code,
        trim(id_estado)                             as state_code,
        trim(nom_modalidadeoperacao)                as operation_mode,

        -- wind
        val_ventoverificado                         as wind_speed_ms,
        case trim(nom_origemvento)
            when 'Supervisão' then 'scada'
            when 'Agente'     then 'agent'
            else trim(nom_origemvento)
        end                                         as wind_data_source,
        flg_dadoventoinvalido = 1                   as is_wind_invalid,
        flg_dadoventosupervisaoinvalido = 1         as is_wind_scada_invalid,

        -- generation
        val_geracaoestimada                         as estimated_generation_mw,
        case trim(nom_origemgeracaoreferencia)
            when 'Curva'                               then 'power_curve'
            when 'Sem curva'                           then 'no_curve'
            when 'Períodos Anteriores'                 then 'previous_periods'
            when 'Garantia Física'                     then 'physical_guarantee'
            when 'Períodos Anteriores/Garantia Física' then 'previous_periods_or_physical_guarantee'
            else trim(nom_origemgeracaoreferencia)
        end                                         as estimate_method,
        val_geracaoreferenciafinal                  as final_reference_generation_mw,
        val_geracaoverificada                       as actual_generation_mw,
        flg_geracaorestrita = 1                     as is_curtailed,

        -- lineage
        _source_month                               as source_month,
        _source_file                                as source_file,
        _loaded_at                                  as loaded_at

    from source

),

deduplicated as (

    -- ONS repeats a few rows (April 2025, two plants). Keep one row per plant and interval:
    -- prefer the row that has an estimate, then the higher actual generation.
    select *
    from renamed
    qualify row_number() over (
        partition by plant_ceg, interval_start_at
        order by estimated_generation_mw is null, actual_generation_mw desc
    ) = 1

)

select * from deduplicated
