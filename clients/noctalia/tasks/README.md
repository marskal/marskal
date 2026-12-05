# Marskal for Noctalia

A bar count for today's agenda, and a panel that marks a task Done
(ADR 0043). The plugin runs the `marskal` binary. It does not keep its
own copy of your tasks.

The source directory is `clients/noctalia`, one level up. Point a Noctalia
path source at that directory and enable `marskal/tasks`. Then add the
agenda widget from the bar's Add Widget picker. A click opens the panel.

`marskal` must be on `PATH` and signed in, and that binary must include
`marskal agenda`. The command setting can name another path.
