# Construct a validated struct

Implement `Job.new/1` for maps with atom keys. Return `{:ok, %Job{}}` for a
non-empty binary `:id` and a priority of `:low`, `:normal`, or `:high`.
An omitted priority defaults to `:normal`. Ignore unrelated keys.

Check the ID first. Missing or invalid IDs return `{:error, :invalid_id}`.
An explicitly invalid priority, including `nil`, returns
`{:error, :invalid_priority}`.
