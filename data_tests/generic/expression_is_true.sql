{#
  Fails for every row where the SQL expression is false.
  Use it for rules that link two or more columns.
#}
{% test expression_is_true(model, expression) %}

select *
from {{ model }}
where not ({{ expression }})

{% endtest %}
