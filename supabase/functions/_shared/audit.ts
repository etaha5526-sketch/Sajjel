import { rpc } from './supabase.ts';

/** Audit entry. `summary` must never contain secrets or personal values. */
export async function audit(
  centerId: string | null,
  action: string,
  entity: string,
  entityId: string | null,
  summary: Record<string, unknown>,
  actor: string | null,
): Promise<void> {
  await rpc('svc_audit', {
    p_center_id: centerId,
    p_action: action,
    p_entity: entity,
    p_entity_id: entityId,
    p_summary: summary,
    p_actor: actor,
  });
}
