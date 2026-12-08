import type { PrismaClient } from "@prisma/client";

export type EntitlementDecision =
  | { granted: true; reason: "ok"; limit: number | null }
  | { granted: false; reason: "invalid" | "out_of_scope" | "no_subscription" | "status_not_entitled" | "no_entitlement"; limit: null };

/**
 * Resolves a commercial right for an institution whose ID was already authorized by the server.
 * The database answers only for that institution; callers must still enforce numeric limits.
 */
export async function resolveTenantEntitlement(client: PrismaClient, tenantId: string, key: string): Promise<EntitlementDecision> {
  if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(tenantId)) throw new Error("Invalid tenant ID");
  return client.$transaction(async (tx) => {
    // The context is only a scope; the function refuses any other institution.
    await tx.$queryRaw`SELECT set_config('vinclea.tenant_id', ${tenantId}, true)`;
    const rows = await tx.$queryRaw<Array<{ decision: EntitlementDecision }>>`SELECT public.resolve_tenant_entitlement(${tenantId}::uuid, ${key}) AS decision`;
    return rows[0]?.decision ?? { granted: false, reason: "invalid", limit: null };
  });
}
