-- BE-040/BE-041: keep feedback payloads bounded and describe MCP provenance
-- without guessing which external assistant happened to invoke the tool.
-- Existing source values remain valid; new source values describe app-owned
-- caller categories, not claims about an OAuth provider.
alter table public.feedback
  drop constraint if exists feedback_source_check,
  add constraint feedback_source_check
    check (source in ('claude', 'user', 'mcp', 'in_app_coach')),
  add constraint feedback_detail_length_check
    check (detail is null or char_length(detail) <= 4000),
  add constraint feedback_context_length_check
    check (context is null or char_length(context) <= 16000);
