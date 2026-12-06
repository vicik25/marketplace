export const calls = [];
const rec = (...a) => { calls.push(a); };
function chain(table) {
  const q = { table, ops: [] }; calls.push(['from', table, q.ops]);
  const p = new Proxy(q, { get(t, k) {
    if (k === 'then') return (res) => res({ data: [], error: null, count: 0 });
    return (...args) => { t.ops.push([k, ...args]); if (['single','maybeSingle'].includes(k)) { calls.push(['from', t.table, t.ops]); return Promise.resolve({ data: {id:'x'}, error: null }); } return p; };
  }});
  return p;
}
export const supabase = {
  from: (t) => { const c = chain(t); return c; },
  rpc: async (n, a) => { rec('rpc', n, a); return { data: { ok: true }, error: null }; },
  storage: { from: (b) => ({
    upload: async (p, f, o) => { rec('upload', b, p, o); return { error: null }; },
    createSignedUrl: async (p, s) => { rec('signed', b, p, s); return { data: { signedUrl: 'https://signed/' + p }, error: null }; },
    getPublicUrl: (p) => ({ data: { publicUrl: 'https://pub/' + p } }) }) },
  auth: { getSession: async () => ({ data: { session: { user: { id: 'u1' } } }, error: null }) },
  channel: () => ({ on() { return this; }, subscribe() { return this; } }),
};
export const getSupabaseConfig = () => ({ mediaBucket: 'lapakkita-media', paymentProofBucket: 'lapakkita-payment-proofs' });
