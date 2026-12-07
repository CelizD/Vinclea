import { PrismaClient, type Prisma } from "@prisma/client";
export { PrismaClient };
/** Only call with a tenant ID verified by server-side authorization. */
export async function withTenant<T>(client: PrismaClient, tenantId: string, operation: (tx: Prisma.TransactionClient) => Promise<T>): Promise<T> {
  if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(tenantId)) throw new Error("Invalid tenant ID");
  return client.$transaction(async tx => {
    await tx.$queryRaw`SELECT set_config('vinclea.tenant_id', ${tenantId}, true)`;
    return operation(tx);
  });
}

/** Client must use separate credentials granted only vinclea_auth. */
export function createIdentityLookup(client: PrismaClient) {
  return async (issuer: string, subject: string) => {
    const rows = await client.$queryRaw<Array<{userId: string; status: "ACTIVE" | "SUSPENDED" | "INVITED"}>>`
      SELECT u.id AS "userId", u.status::text AS status
      FROM public.external_identities e JOIN public.users u ON u.id = e.user_id
      WHERE e.issuer = ${issuer} AND e.subject = ${subject}
    `;
    return rows.length === 1 ? rows[0] : null;
  };
}
