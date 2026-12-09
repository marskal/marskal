# The Inertia pages port LiveView pages, and both run side by side until
# the cutover (ADR 0043), so each port repeats what it replaces. The
# LiveView pages are left out until then; remove this when they go.
%{
  ignore: ["lib/marskal_web/live/**"]
}
