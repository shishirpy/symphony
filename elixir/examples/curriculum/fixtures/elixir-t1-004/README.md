# Cursor page stream

Implement `CursorPages.stream/1` with `Stream.resource/3`. Fetching must remain lazy, items must stay
in page order, and a page with a `nil` next cursor must terminate the stream after its items emit.
