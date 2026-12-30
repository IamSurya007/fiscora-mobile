import 'package:flutter_test/flutter_test.dart';
import 'package:fiscora/core/services/sms_parser_service.dart';
import 'package:fiscora/features/accounts/models/account_model.dart';

/// SMS written in the formats Indian banks use (all names, numbers and
/// references are made up). Each case is one that is easy to get wrong.
class Case {
  final String name, sender, body;
  final double? amount; // null = must be ignored
  final bool debit;
  final String? merchant, digits, ref;
  final double? balance;
  final AccountType? type;
  const Case(this.name, this.sender, this.body,
      {this.amount, this.debit = true, this.merchant, this.digits, this.ref, this.balance, this.type});
}

const cases = <Case>[
  // ── Debits ──
  Case('SBI UPI has no currency symbol', 'AX-SBIUPI-S',
      'Dear UPI user A/C X1234 debited by 500.0 on date 14Nov26 trf to SWIGGY Refno 612345678901. If not u? call 1800111109. -SBI',
      amount: 500, merchant: 'Swiggy', digits: 'xx1234', ref: '612345678901', type: AccountType.bank_account),
  Case('account digits before the amount are not the amount', 'VM-AXISBK',
      'A/c no. XX1234 INR 750.00 debited on 14-11-26 at ZOMATO. Avl Bal INR 9,250.50',
      amount: 750, merchant: 'Zomato', digits: 'xx1234', balance: 9250.50),
  Case('HDFC multi-line UPI', 'VM-HDFCBK',
      'Sent Rs.250.00\nFrom HDFC Bank A/C *1234\nTo RAMESH STORES\nOn 14/11/26\nRef 612345678902\nNot You?\nCall 18002586161/SMS BLOCK UPI to 7308080808',
      amount: 250, merchant: 'Ramesh Stores', digits: 'xx1234', ref: '612345678902'),
  Case('ICICI names the payee as credited', 'JM-ICICIT-S',
      'ICICI Bank Acct XX123 debited for Rs 240.00 on 14-Nov-26; BIG BAZAAR credited. UPI:612345678903. Call 18002662 for dispute. SMS BLOCK 123 to 9215676766.',
      amount: 240, merchant: 'Big Bazaar', digits: 'xx123', ref: '612345678903'),
  Case('Kotak sends to a VPA', 'VM-KOTAKB',
      'Sent Rs.99.00 from Kotak Bank AC X1234 to paytmqr281@paytm on 14-11-26.UPI Ref 612345678904. Not you, https://kotak.com/KBANKT/Fraud',
      amount: 99, merchant: 'Paytmqr281', digits: 'xx1234', ref: '612345678904'),
  Case('VPA with the name in brackets', 'VM-HDFCBK',
      'Rs.120.00 debited from a/c **1234 to VPA 9876543210@ybl (CHAI POINT) on 14-11-26. UPI Ref No 612345678905',
      amount: 120, merchant: 'Chai Point', digits: 'xx1234'),
  Case('merchant with punctuation', 'VM-HDFCBK',
      "Rs.310.00 debited from a/c **1234 to McDonald's & Co on 14-11-26. Avl bal: Rs.1,000.00",
      amount: 310, merchant: "Mcdonald's & Co", balance: 1000),
  Case('credit card spend', 'AD-SBICRD-S',
      'Rs.1,299.00 spent on your SBI Credit Card ending 4321 at AMAZON on 14/11/26. Trxn. not done by you? Report at https://sbicard.com/Dispute',
      amount: 1299, merchant: 'Amazon', digits: 'xx4321', type: AccountType.credit_card),
  Case('ICICI card spend, limit is not the balance', 'VM-ICICIB',
      'INR 2,450.00 spent using ICICI Bank Card XX9003 on 14-Nov-26 on MYNTRA. Avl Limit: INR 97,550.00. If not you, call 1800 2662/SMS BLOCK 9003 to 9215676766.',
      amount: 2450, merchant: 'Myntra', digits: 'xx9003', type: AccountType.credit_card),
  Case('HDFC card paid by UPI says only "Txn"', 'VM-HDFCBK-S',
      'Txn Rs.54.00\nOn HDFC Bank Card 1234\nAt *1ab0@paytm \nby UPI 612345678913\nOn 30-12\nNot You?\nCall 18002586161/SMS BLOCK CC 1234 to 7308080808',
      amount: 54, merchant: '1ab0', digits: 'xx1234', ref: '612345678913', type: AccountType.credit_card),
  Case('transaction of an amount on a card', 'VM-ICICIB',
      'Transaction of INR 640.00 on ICICI Bank Card XX9003 at DMART on 14-Nov-26.',
      amount: 640, merchant: 'Dmart', digits: 'xx9003', type: AccountType.credit_card),
  Case('refund of a card transaction is money in', 'VM-HDFCBK-S',
      'Refund for Txn Rs.54.00 on HDFC Bank Card 1234 at DMART received on 14-11-26.',
      amount: 54, debit: false, digits: 'xx1234'),
  Case('declined card transaction', 'VM-HDFCBK-S', 'Txn Rs.54.00 on HDFC Bank Card 1234 at DMART was declined.'),
  Case('debit card number is not the account number', 'VM-HDFCBK',
      'Rs.800.00 spent via Debit Card xx5678 at DMART on 14-11-26. Avl bal INR 5,000.00',
      amount: 800, merchant: 'Dmart', digits: '', balance: 5000, type: AccountType.bank_account),
  Case('card bill paid from a bank account is a bank debit', 'VM-HDFCBK',
      'Rs.5,000.00 debited from a/c XX1234 towards credit card bill payment on 14-11-26.',
      amount: 5000, digits: 'xx1234', type: AccountType.bank_account),
  Case('ATM withdrawal', 'AX-ATMSBI',
      'Rs.2000 withdrawn from A/c XX1234 at ATM S1BW0001 on 14Nov26. Avl Bal Rs.8000.00',
      amount: 2000, merchant: 'ATM Withdrawal', balance: 8000),
  Case('a debit that explains what happens on failure', 'VM-AXISBK',
      'INR 100.00 debited from A/c XX1234 to RAVI. If the payment failed, amount will be credited back in 3 days.',
      amount: 100, merchant: 'Ravi'),
  Case('cashback mentioned after a payment', 'VK-PAYTMB',
      'Paid Rs.200 to METRO CARD from Paytm Wallet. You got Rs.5 cashback.',
      amount: 200, merchant: 'Metro Card', type: AccountType.wallet),
  Case('Axis multi-line UPI with slash segments', 'AX-AXISBK-S',
      'INR 180.00 debited\nA/c no. XX1234\n14-11-26, 10:12:01\nUPI/P2M/612345678911/BLUE TOKAI\nNot you? SMS BLOCKUPI Cust ID to 919951860002\nAxis Bank',
      amount: 180, merchant: 'Blue Tokai', digits: 'xx1234', ref: '612345678911'),
  Case('amount deducted', 'VM-CANBNK',
      'Rs 236 deducted from your a/c XX1234 towards SMS charges. Avl Bal: Rs 764.00',
      amount: 236, digits: 'xx1234', balance: 764),
  Case('small bank not named in the header', 'AX-XYZBNK',
      'Your A/c XX1234 is debited with Rs 60.00 on 14-11-26 to RAVI. Ref 612345678912',
      amount: 60, merchant: 'Ravi', digits: 'xx1234'),
  Case('account mask followed by more than four digits', 'BP-SBIINB',
      'Your A/C XXXXX121234 has a debit by transfer of Rs 118.00 on 14/11/26. Avl Bal Rs 10,234.50. Download YONO',
      amount: 118, digits: 'xx1234', balance: 10234.50),
  Case('Dr. and Cr. abbreviations', 'AX-BOBSMS',
      'Rs.100 Dr. from A/C XXXXXX1234 and Cr. to ravi@ybl. Ref:612345678901. AvlBal:Rs900.10(2026:11:14 10:10:10).',
      amount: 100, merchant: 'Ravi', digits: 'xx1234', balance: 900.10, ref: '612345678901'),
  Case('Axis card with the shop on its own line', 'AX-AXISBK',
      'Spent INR 349\nAxis Bank Card no. XX4321\n14-11-26 10:10:10 IST\nZOMATO\nAvl Limit: INR 99651\nNot you? SMS BLOCK 4321 to 919951860002',
      amount: 349, merchant: 'Zomato', digits: 'xx4321', type: AccountType.credit_card),
  Case('ACH debit names the biller after codes', 'VM-HDFCBK',
      'UPDATE: INR 1,500.00 debited from HDFC Bank XX1234 on 14-NOV-26. Info: ACH D- TP ACH NETFLIX-1234567. Avl bal:INR 12,345.67',
      amount: 1500, merchant: 'Netflix', digits: 'xx1234', balance: 12345.67),

  // ── Credits ──
  Case('UPI credit from a VPA', 'VM-HDFCBK',
      'Credit Alert! Rs.5000.00 credited to HDFC Bank A/c XX1234 on 14-11-26 from VPA anita.k@okaxis (UPI 612345678906)',
      amount: 5000, debit: false, merchant: 'Anita.k', digits: 'xx1234', ref: '612345678906'),
  Case('ICICI credit', 'JM-ICICIT-S',
      'Dear Customer, Acct XX123 is credited with Rs 1500.00 on 14-Nov-26 from JOHN DOE. UPI:612345678907-ICICI Bank.',
      amount: 1500, debit: false, merchant: 'John Doe', digits: 'xx123'),
  Case('salary by NEFT', 'VM-HDFCBK',
      'Update! INR 85,000.00 deposited in HDFC Bank A/c XX1234 on 30-NOV-26 for NEFT Cr-CITI0000001-ACME CORP-SALARY NOV. Avl bal INR 1,20,000.75. Cheque deposits in A/C are subject to clearing',
      amount: 85000, debit: false, merchant: 'Acme Corp', digits: 'xx1234', balance: 120000.75),
  Case('SBI UPI credit has no currency symbol', 'AX-SBIUPI-S',
      'Dear SBI User, your A/c X1234-credited by Rs.700 on 14Nov26 transfer from SITA DEVI Ref No 612345678908 -SBI',
      amount: 700, debit: false, merchant: 'Sita Devi', digits: 'xx1234'),
  Case('reversal of a debit', 'VM-AXISBK',
      'INR 450.00 debited from A/c XX1234 on 14-11-26 has been reversed. Avl Bal INR 3,000.00',
      amount: 450, debit: false, balance: 3000),
  Case('credited to your account does not name a merchant', 'VM-AXISBK',
      'INR 90.00 credited to your account XX1234 on 14-11-26.',
      amount: 90, debit: false, merchant: 'Unknown Merchant'),

  Case('failed payment that was refunded', 'VM-HDFCBK',
      'Your payment of Rs 640.00 to IRCTC has failed. Rs 640.00 has been refunded to A/c XX1234.',
      amount: 640, debit: false, digits: 'xx1234'),

  // ── Not transactions ──
  Case('failed payment with a promise to refund', 'VM-HDFCBK',
      'Your UPI payment of Rs 640.00 to IRCTC has failed. If any amount was debited it will be refunded in 3 days.'),
  Case('cashback advert', 'AX-HDFCBK',
      'Get Rs 500 cashback on spends of Rs 5000 with your HDFC Bank Credit Card.'),
  Case('balance enquiry', 'AX-HDFCBK',
      'Available Bal in HDFC Bank A/c XX1234 as on 14-NOV-26 is INR 5,000.00.'),
  Case('insurer receipt', 'VM-HDFCLI',
      'We have received your premium of Rs 12,000 for policy 12345678. Thank you.'),
  Case('future auto-debit', 'VM-HDFCBK',
      'Rs.499.00 will be auto-debited on 16-11-26 from A/c XX1234 towards NETFLIX. Maintain balance.'),
  Case('future debit phrased "to be debited"', 'VM-ICICIB',
      'Your SIP of Rs 2000 is scheduled to be debited from Acct XX123 on 20-Nov-26.'),
  Case('mandate created', 'VM-AXISBK',
      'UPI AutoPay mandate for payment of Rs 299 to SPOTIFY has been successfully created. UMN abc@axis'),
  Case('card statement', 'VM-ICICIB',
      'ICICI Bank Credit Card XX9003 statement is generated. Total due Rs 12,400.00, min due Rs 620.00, to be paid by 05-Dec-26.'),
  Case('biller receipt repeats the bank SMS', 'JK-JIOPAY',
      'Payment of Rs 799 received for your Jio number 98XXXXXX10. Thank you.'),
  Case('shop order', 'VM-FLPKRT',
      'Your order of Rs.1,499 is confirmed. Paid via UPI. Track it in the app.'),
  Case('loan advert', 'VM-HDFCBK',
      'You are eligible for a loan up to Rs 5,00,000 credited in 10 seconds. T&C apply.'),
  Case('money request', 'VM-SBIUPI',
      'RAVI has requested money of Rs 500 from you. On approving, Rs 500 will be debited from your A/c.'),
];

void main() {
  for (final c in cases) {
    test(c.name, () {
      final p = SmsParserService.parseSmsBody(c.body, DateTime(2026, 11, 14), sender: c.sender);
      if (c.amount == null) {
        expect(p, isNull, reason: 'should be ignored, got ${p?.amount} ${p?.merchant}');
        return;
      }
      expect(p, isNotNull, reason: 'should be read as a transaction');
      expect(p!.amount, c.amount);
      expect(p.isDebit, c.debit);
      if (c.merchant != null) expect(p.merchant, c.merchant);
      if (c.digits != null) expect(p.accountSnippet, c.digits);
      if (c.type != null) expect(p.accountType, c.type);
      if (c.ref != null) expect(p.ref, c.ref);
      if (c.balance != null) expect(p.balance, c.balance);
      if (c.type == AccountType.credit_card) expect(p.balance, isNull);
    });
  }
}
