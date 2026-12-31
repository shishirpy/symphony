# Implement a job source behaviour

Declare `fetch/1` as a required callback in `JobSource`. The callback accepts
keyword options and returns `{:ok, [Job.t()]}` or `{:error, :unavailable}`.
Declare `@behaviour JobSource` and annotate the implementation with `@impl`
in `MemoryJobSource`.

Return `{:error, :unavailable}` when `:available` is explicitly false.
Otherwise return the jobs from `:jobs` in input order. Missing `:jobs`
defaults to an empty list. The fixture provides the `Job` type.
