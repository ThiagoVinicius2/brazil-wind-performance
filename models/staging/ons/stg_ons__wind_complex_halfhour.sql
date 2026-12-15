-- One wind complex (a group of plants sharing a grid connection), one 30-minute interval.
-- A few "complexes" are a single plant; for those plant_ceg is filled, otherwise it is null.
-- Power columns (_mw) are the average power over the interval: energy in MWh = value * 0.5.

with source as (

    select * from {{ source('ons', 'wind_complex_halfhour') }}

),

renamed as (

    select
        -- keys
        trim(id_ons)                                as complex_ons_id,
        din_instante                                as interval_start_at,

        -- complex and where it sits
        trim(nom_usina)                             as complex_name,
        nullif(trim(ceg), '-')                      as plant_ceg,
        trim(id_subsistema)                         as subsystem_code,
        trim(nom_subsistema)                        as subsystem_name,
        trim(id_estado)                             as state_code,
        trim(nom_estado)                            as state_name,
        trim(id_pontoconexao)                       as connection_point_id,
        trim(nom_pontoconexao)                      as connection_point_name,
        trim(nom_agenteoperador)                    as operator_agent,

        -- power
        val_disponibilidade                         as available_capacity_mw,
        val_geracao                                 as actual_generation_mw,
        val_geracaoreferencia                       as reference_generation_mw,
        val_geracaoreferenciafinal                  as final_reference_generation_mw,
        val_geracaolimitada                         as generation_limit_mw,
        val_geracaonaorealizadaapurada              as unrealized_generation_mw,

        -- curtailment (all null when the complex was not curtailed in the interval)
        cod_razaorestricao is not null              as is_curtailed,
        cod_razaorestricao                          as curtailment_reason_code,
        cod_origemrestricao                         as curtailment_origin_code,
        trim(dsc_restricao)                         as curtailment_description,
        num_minutos_restricao                       as curtailed_minutes,
        num_minutos_ene                             as curtailed_minutes_energy,
        num_minutos_rel                             as curtailed_minutes_reliability,
        num_minutos_cnf                             as curtailed_minutes_external_unavailability,

        -- lineage
        _source_month                               as source_month,
        _source_file                                as source_file,
        _loaded_at                                  as loaded_at

    from source

)

select * from renamed
