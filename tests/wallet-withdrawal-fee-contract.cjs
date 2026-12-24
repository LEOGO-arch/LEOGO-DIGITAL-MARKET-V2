'use strict';const fs=require('node:fs'),assert=require('node:assert/strict'),path=require('node:path');const read=p=>fs.readFileSync(path.join(__dirname,'..',p),'utf8');
const html=read('admin/index.html'),admin=read('admin/admin.js'),customer=read('index.html'),wallet=read('js/wallet.js');
assert.ok(html.includes('id="walletWithdrawalChargesForm"')&&html.includes('id="walletWithdrawalTariffRows"')&&html.includes('id="walletWithdrawalAddBand"'));
assert.ok(admin.includes("admin_save_wallet_withdrawal_tariff")&&admin.includes("p_revision:loadedWithdrawalTariff.revision")&&admin.includes("adminHas('fees.manage')"));
assert.ok(customer.includes('id="walletWithdrawalFeeQuote"')&&customer.includes('displayed withdrawal charge'));
assert.ok(wallet.includes('expected_fee:acceptedQuote.fee')&&wallet.includes('acceptedQuote.total > calculateTotals().withdrawable'));
assert.ok(wallet.includes('withdrawal_fee_kes')&&wallet.includes('get_wallet_withdrawal_fee_quote'));
new Function(admin);new Function(wallet);
console.log('Withdrawal fee Admin and customer contracts verified.');
