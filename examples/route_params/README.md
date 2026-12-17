# Named route parameters

Run from the SeedWeb directory after building Seed:

    SEEDC=/opt/sandbox/seed-lang/.build/seedc
    $SEEDC examples/route_params/main.sd build/route-params

Routes use :name for one non-empty path segment, such as
/systems/:system_id. The request context exposes the matched value through
web_framework_request_parameter. Values remain percent-encoded, so %2F stays
within its original segment; decode only when the application needs it. Segments beginning with a colon in a request remain literal values.
Static routes outrank parameterized routes. Registration rejects overlapping
patterns with equal specificity, duplicate parameter names, and malformed
parameter declarations.

Query parameters are decoded separately; duplicate query values are rejected by the request-context helper. Both path and query helpers can validate strictly positive 64-bit integer values without overflow.