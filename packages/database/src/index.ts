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
