import type { PrismaClient } from "@prisma/client";

export type OidcTransaction = {
  state: string;
  verifier: string;
  nonce: string;
};

export function createOidcTransactionStore(client: PrismaClient) {
  return {
    async save(digest: string, transaction: OidcTransaction) {
      await client.$executeRaw`
        INSERT INTO public.oidc_transactions (digest, state, verifier, nonce, expires_at)
        VALUES (${digest}, ${transaction.state}, ${transaction.verifier},
          ${transaction.nonce}, now() + interval '5 minutes')
      `;
    },
    async consume(digest: string, state: string) {
      const records = await client.$queryRaw<OidcTransaction[]>`
        DELETE FROM public.oidc_transactions
        WHERE digest = ${digest} AND state = ${state} AND expires_at > now()
        RETURNING state, verifier, nonce
      `;
      return records[0] ?? null;
    },
  };
}
