# Build a completed-job report

Implement `JobReport.summarize/1` for a list of the supplied `Job` structs.
Count jobs with status `:completed` by owner. Each result row has the shape
`%{owner: owner, count: count}`.

Sort rows by descending count, then by ascending owner for ties. Omit owners
with no completed jobs. Return an empty list for an empty input or a list
without completed jobs.
