// Every currency the app offers, wherever one is picked: a transaction's own
// currency and its other-currency amounts, receipt review, budget plans, and
// the preferred currency in Profile. The order matters: a newly added
// other-currency row starts on the first one not already used.
const supportedCurrencies = [
  'AED',
  'IDR',
  'SGD',
  'THB',
  'USD',
  'JPY',
  'EUR',
  'GBP',
  'MYR',
  'KRW',
  'AUD',
  'CNY',
  'HKD',
];

const defaultCurrency = 'AED';
