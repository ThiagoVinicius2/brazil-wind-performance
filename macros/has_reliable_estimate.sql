{#
  True when the ONS generation estimate for a plant half-hour can be trusted:
  it comes from the plant's power curve and the wind reading ONS used is valid.
  Used by fct_plant_halfhour and by the test that reconciles it with staging,
  so both apply exactly the same rule.
#}
{% macro has_reliable_estimate() %}
(
    estimated_generation_mw is not null
    and estimate_method = 'power_curve'
    and not is_wind_invalid
)
{% endmacro %}
