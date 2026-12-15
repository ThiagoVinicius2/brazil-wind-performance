-- One generating unit (a turbine group, a hydro unit, ...), all technologies.
-- Kept at unit grain here; it is filtered to wind and summed per plant in the intermediate layer.

with source as (

    select * from {{ source('ons', 'generation_capacity') }}

),

renamed as (

    select
        -- keys
        trim(cod_equipamento)                       as generating_unit_code,
        trim(ceg)                                   as plant_ceg,

        -- plant
        trim(nom_usina)                             as plant_name,
        case trim(nom_tipousina)
            when 'EOLIELÉTRICA'  then 'wind'
            when 'FOTOVOLTAICA'  then 'solar'
            when 'HIDROELÉTRICA' then 'hydro'
            when 'TÉRMICA'       then 'thermal'
            when 'NUCLEAR'       then 'nuclear'
            else trim(nom_tipousina)
        end                                         as plant_type,
        trim(nom_combustivel)                       as fuel,
        trim(nom_modalidadeoperacao)                as operation_mode,
        trim(id_subsistema)                         as subsystem_code,
        trim(nom_subsistema)                        as subsystem_name,
        trim(id_estado)                             as state_code,
        trim(nom_estado)                            as state_name,
        trim(nom_agenteproprietario)                as owner_agent,
        trim(nom_agenteoperador)                    as operator_agent,

        -- unit
        trim(nom_unidadegeradora)                   as generating_unit_name,
        trim(num_unidadegeradora)                   as generating_unit_number,
        val_potenciaefetiva                         as effective_capacity_mw,

        -- dates arrive as text 'YYYY-MM-DD'
        cast(dat_entradateste as date)              as test_start_date,
        cast(dat_entradaoperacao as date)           as commercial_operation_date,
        cast(dat_desativacao as date)               as decommissioning_date,

        -- lineage
        _source_file                                as source_file,
        _loaded_at                                  as loaded_at

    from source

)

select * from renamed
