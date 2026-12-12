-- Names the sessions a draft still has to place (UI: calendar "Sesiones por colocar"). Read-only; no data changes.
-- Pending = every occurrence the snapshot requires that has no assignment in the version, plus the snapshot's own `unscheduled` entries
-- (group/subject pairs that never became a requirement, e.g. no teacher assigned). Capped at 200 items; `total` is the exact count.
CREATE FUNCTION public.schedule_pending_json(target_tenant uuid, target_version uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $fn$
  WITH snap AS (
    SELECT s.document AS doc FROM public.schedule_versions v
    JOIN public.scheduling_snapshots s ON s.tenant_id = v.tenant_id AND s.id = v.snapshot_id
    WHERE v.tenant_id = target_tenant AND v.id = target_version
  ), todo AS (
    SELECT r.value AS req, o.n AS occurrence
    FROM snap, jsonb_array_elements(snap.doc->'requirements') r(value)
    CROSS JOIN LATERAL generate_series(0, (r.value->>'sessionsPerWeek')::integer - 1) o(n)
    WHERE NOT EXISTS (SELECT 1 FROM public.schedule_assignments a
                      WHERE a.tenant_id = target_tenant AND a.version_id = target_version AND a.requirement_id = r.value->>'id' AND a.occurrence = o.n)
  ), named AS (
    SELECT t.req->>'id' AS rid, t.occurrence,
      jsonb_build_object('requirementId', t.req->>'id', 'occurrence', t.occurrence, 'blocksPerSession', (t.req->>'blocksPerSession')::integer,
        'subject', (SELECT sb.code FROM public.academic_subjects sb WHERE sb.tenant_id = target_tenant AND sb.id = (t.req->>'subjectId')::uuid),
        'teacher', (SELECT te.code FROM public.academic_teachers te WHERE te.tenant_id = target_tenant AND te.id = (t.req->>'teacherId')::uuid),
        'groups', (SELECT coalesce(jsonb_agg(g.code ORDER BY g.code), '[]'::jsonb) FROM public.academic_groups g
                   WHERE g.tenant_id = target_tenant AND g.id::text IN (SELECT jsonb_array_elements_text(t.req->'groupIds')))) AS item
    FROM todo t
  )
  SELECT jsonb_build_object(
    'total', (SELECT count(*) FROM named),
    'items', (SELECT coalesce(jsonb_agg(l.item ORDER BY l.rid, l.occurrence), '[]'::jsonb) FROM (SELECT * FROM named ORDER BY rid, occurrence LIMIT 200) l),
    'unassigned', (SELECT coalesce(jsonb_agg(jsonb_build_object(
        'group', (SELECT g.code FROM public.academic_groups g WHERE g.tenant_id = target_tenant AND g.id = (e.value->>'groupId')::uuid),
        'subject', (SELECT sb.code FROM public.academic_subjects sb WHERE sb.tenant_id = target_tenant AND sb.id = (e.value->>'subjectId')::uuid),
        'reason', e.value->>'reason')), '[]'::jsonb)
      FROM snap, LATERAL (SELECT value FROM jsonb_array_elements(snap.doc->'unscheduled') LIMIT 200) e))
$fn$;
ALTER FUNCTION public.schedule_pending_json(uuid, uuid) OWNER TO vinclea_structure;
REVOKE ALL ON FUNCTION public.schedule_pending_json(uuid, uuid) FROM PUBLIC, vinclea_runtime;

DO $patch$
DECLARE def text; patched text;
BEGIN
  def := pg_get_functiondef('public.read_schedule_version(text, uuid, uuid, uuid)'::regprocedure);
  IF (length(def) - length(replace(def, $q$'blocks', (SELECT s.document->'blocks'$q$, ''))) <> length($q$'blocks', (SELECT s.document->'blocks'$q$) THEN
    RAISE EXCEPTION 'read_schedule_version: unexpected definition';
  END IF;
  patched := replace(def, $q$'blocks', (SELECT s.document->'blocks'$q$, $q$'pending', public.schedule_pending_json(target_tenant, v.id), 'blocks', (SELECT s.document->'blocks'$q$);
  IF patched = def THEN RAISE EXCEPTION 'read_schedule_version patch did not apply'; END IF;
  EXECUTE patched;
END $patch$;
