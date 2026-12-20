class User {
  final int id;
  final String name;
  final String? preferredCurrency;
  final int? preferredPaymentMethodId;

  const User({
    required this.id,
    required this.name,
    this.preferredCurrency,
    this.preferredPaymentMethodId,
  });

  factory User.fromJson(Map<String, dynamic> j) => User(
        id: j['id'],
        name: j['name'] ?? '',
        preferredCurrency: j['preferred_currency'],
        preferredPaymentMethodId: j['preferred_payment_method_id'],
      );
}
