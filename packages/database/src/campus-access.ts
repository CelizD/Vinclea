import type { PrismaClient } from "@prisma/client";

export async function findAuthorizedCampus(
  client: PrismaClient,
  userId: string,
  tenantId: string,
  campusId: string,
) {
  return client.$transaction(async (tx) => {
    // A requested scope is used only for RLS. The query independently verifies membership and access.
    await tx.$queryRaw`SELECT set_config('vinclea.tenant_id', ${tenantId}, true)`;
    const campuses = await tx.$queryRaw<Array<{ id: string; code: string; name: string }>>`
      SELECT c.id, c.code, c.name
      FROM public.campuses c
      JOIN public.tenants t ON t.id = c.tenant_id AND t.status = 'ACTIVE'
      WHERE c.id = ${campusId}::uuid AND c.tenant_id = ${tenantId}::uuid
        AND EXISTS (
          SELECT 1
          FROM public.memberships m
          JOIN public.campus_grants g ON g.tenant_id = m.tenant_id AND g.membership_id = m.id
          JOIN public.membership_roles mr ON mr.tenant_id = m.tenant_id AND mr.membership_id = m.id
          JOIN public.role_permissions rp ON rp.tenant_id = mr.tenant_id AND rp.role_id = mr.role_id
          JOIN public.permissions p ON p.id = rp.permission_id
          WHERE m.tenant_id = c.tenant_id AND m.user_id = ${userId}::uuid AND m.status = 'ACTIVE'
            AND g.campus_id = c.id AND p.key = 'campus:read'
        )
    `;
    return campuses[0] ?? null;
  });
}
