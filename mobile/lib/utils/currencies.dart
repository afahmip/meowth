// Every currency the app offers, wherever one is picked: a transaction's own
// currency and its other-currency amounts, receipt review, budget plans, and
// the preferred currency in Profile. The order matters: a newly added
// other-currency row starts on the first one not already used.
//
// A value that is already saved, or read off a receipt, in some other currency
// stays selectable where it appears instead of being changed.
const supportedCurrencies = [
  'AED',
  'IDR',
  'SGD',
  'JPY',
  'MYR',
  'USD',
];

const defaultCurrency = 'AED';
