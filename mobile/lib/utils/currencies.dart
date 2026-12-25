const supportedCurrencies = ['AED', 'IDR', 'SGD', 'THB', 'USD'];

const defaultCurrency = 'AED';

// Currencies offered when making a budget plan. A plan is its own little
// world (a trip abroad, say) and never has to match a transaction, so this
// is wider than supportedCurrencies — it starts with those, then adds common
// travel currencies.
const planCurrencies = [
  ...supportedCurrencies,
  'JPY',
  'EUR',
  'GBP',
  'MYR',
  'KRW',
  'AUD',
  'CNY',
  'HKD',
];
