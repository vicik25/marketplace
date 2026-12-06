import * as api from './api.js';
import { calls } from './supabaseClient.js';
const names = Object.keys(api).sort();
console.log('jumlah ekspor:', names.length);

// semua nama dari api.js ASLI harus tetap ada
const lama = ['normalizeWaNumber','waToInternalEmail','isStoreOpenNow','signUpCustomer','signUpOwner','registerOwner','signInWithWa','signOut','getSession','getCurrentProfile','fetchVenues','fetchVenueDetail','fetchMarketplaceStores','fetchStoreDetail','getAvailableTables','createOrder','fetchMyOrders','submitReview','setStorePin','verifyStorePin','fetchOwnerProducts','saveProductWithCost','createPosOrder','fetchStoreOrders','updateOrderStatus','markCashPaymentPaid','getReport','fetchExpenses','createExpense','uploadMedia','registerPushToken','fetchNotifications','markNotificationRead','subscribeStoreOrders','subscribeCustomerOrders','subscribeNotifications'];
const hilang = lama.filter(n => typeof api[n] !== 'function');
console.log('fungsi lama hilang:', hilang.length ? hilang : 'tidak ada (36/36 ada)');
const baru = ['getStorePaymentInfo','saveStorePaymentSettings','uploadPaymentProof','getPaymentProofUrl','confirmPayment','rejectPaymentProof','sendQuickMessage','uploadPreRegisterMedia','uploadStoreQris'];
console.log('fungsi baru ada:', baru.every(n => typeof api[n] === 'function'), '| PAYMENT_METHODS =', api.PAYMENT_METHODS);

const file = (type, size=1000) => ({ type, size });
const t = async (label, fn) => { try { const r = await fn(); console.log('OK  ', label); return r; } catch (e) { console.log('ERR ', label, '->', e.message); } };

await t('createOrder metode salah (dana) ditolak di klien', () => api.createOrder({ storeId:'s', items:[], modeLayanan:'take_away', paymentChannel:'dana' }));
await t('createOrder qris', () => api.createOrder({ storeId:'s', items:[], modeLayanan:'take_away', paymentChannel:'qris' }));
await t('uploadPaymentProof pdf ditolak', () => api.uploadPaymentProof('o1', file('application/pdf')));
await t('uploadPaymentProof >2MB ditolak', () => api.uploadPaymentProof('o1', file('image/png', 3*1024*1024)));
calls.length = 0;
await t('uploadPaymentProof jpg', () => api.uploadPaymentProof('o1', file('image/jpeg')));
console.log('  panggilan:', JSON.stringify(calls.map(c => c.slice(0,3))));
await t('saveStorePaymentSettings qris tanpa gambar ditolak', () => api.saveStorePaymentSettings('s', { metodeAktif:{ qris:true } }));
await t('saveStorePaymentSettings transfer tanpa rekening ditolak', () => api.saveStorePaymentSettings('s', { metodeAktif:{ transfer:true }, bank:'BCA' }));
await t('saveStorePaymentSettings metode ngawur ditolak', () => api.saveStorePaymentSettings('s', { metodeAktif:{ dana:true } }));
await t('saveStorePaymentSettings valid', () => api.saveStorePaymentSettings('s', { metodeAktif:{ tunai:true, qris:true }, qrisUrl:'https://x/q.png' }));
calls.length = 0;
await t('confirmPayment', () => api.confirmPayment('o1'));
await t('markCashPaymentPaid (alias)', () => api.markCashPaymentPaid('o1'));
await t('rejectPaymentProof', () => api.rejectPaymentProof('o1', 'Nominal beda'));
await t('sendQuickMessage semua', () => api.sendQuickMessage('s', 'Toko tutup'));
await t('getPaymentProofUrl', async () => (await api.getPaymentProofUrl('o1/a.jpg')));
console.log('  rpc:', JSON.stringify(calls.filter(c=>c[0]==='rpc').map(c => c[1] + JSON.stringify(c[2]))));
await t('fetchMarketplaceStores sanitasi pencarian', async () => { calls.length = 0; await api.fetchMarketplaceStores({ search: 'ayam,(x)\\y' }); const or = calls.flatMap(c => c[2] || []).find(o => o[0]==='or'); console.log('  filter or =', or && or[1]); });
await t('fetchStoreDetail memakai view ulasan', async () => { calls.length = 0; await api.fetchStoreDetail('x').catch(()=>{}); console.log('  tabel dibaca:', [...new Set(calls.filter(c=>c[0]==='from').map(c=>c[1]))].join(', ')); });
await t('uploadStoreQris path', async () => { calls.length = 0; const u = await api.uploadStoreQris('S1', file('image/png')); console.log('  ', u); });
await t('uploadPreRegisterMedia path', async () => { const u = await api.uploadPreRegisterMedia('U1', 'logo.png', file('image/png')); console.log('  ', u); });
