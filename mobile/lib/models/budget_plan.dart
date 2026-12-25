// One line of a budget plan. [amount] is the price of a single unit, so the
// line costs [total] = amount × quantity.
class BudgetPlanItem {
  final int id;
  final String description;
  final double amount;
  final int quantity;
  final int? categoryId;
  final double total;

  const BudgetPlanItem({
    required this.id,
    required this.description,
    required this.amount,
    this.quantity = 1,
    this.categoryId,
    required this.total,
  });

  factory BudgetPlanItem.fromJson(Map<String, dynamic> j) {
    final amount = (j['amount'] as num?)?.toDouble() ?? 0;
    final quantity = (j['quantity'] as num?)?.toInt() ?? 1;
    return BudgetPlanItem(
      id: j['id'],
      description: j['description'] ?? '',
      amount: amount,
      quantity: quantity,
      categoryId: j['category_id'],
      total: (j['total'] as num?)?.toDouble() ?? amount * quantity,
    );
  }
}

// A saved budget plan — a named list of priced items in one currency, e.g.
// "Trip to Japan". The list endpoint leaves [items] empty and only fills in
// [itemCount] and [total]; the single-plan endpoint returns everything.
class BudgetPlan {
  final int id;
  final String name;
  final String notes;
  final String currency;
  final double total;
  final int itemCount;
  final List<BudgetPlanItem> items;
  final String? createdByName;
  final String createdAt;
  final String updatedAt;

  const BudgetPlan({
    required this.id,
    required this.name,
    this.notes = '',
    required this.currency,
    this.total = 0,
    this.itemCount = 0,
    this.items = const [],
    this.createdByName,
    this.createdAt = '',
    this.updatedAt = '',
  });

  factory BudgetPlan.fromJson(Map<String, dynamic> j) {
    final items = (j['items'] as List? ?? []).map((e) => BudgetPlanItem.fromJson(e)).toList();
    return BudgetPlan(
      id: j['id'],
      name: j['name'] ?? '',
      notes: j['notes'] ?? '',
      currency: j['currency'] ?? 'AED',
      total: (j['total'] as num?)?.toDouble() ?? 0,
      itemCount: (j['item_count'] as num?)?.toInt() ?? items.length,
      items: items,
      createdByName: j['created_by_name'],
      createdAt: j['created_at'] ?? '',
      updatedAt: j['updated_at'] ?? '',
    );
  }
}

class BudgetPlanItemInput {
  final String description;
  final double amount;
  final int quantity;
  final int? categoryId;

  const BudgetPlanItemInput({
    required this.description,
    required this.amount,
    this.quantity = 1,
    this.categoryId,
  });

  Map<String, dynamic> toJson() => {
        'description': description,
        'amount': amount,
        'quantity': quantity,
        'category_id': categoryId,
      };
}

// What gets sent to create a plan, or to replace an existing one — updating
// sends the whole plan, items included.
class BudgetPlanInput {
  final String name;
  final String notes;
  final String currency;
  final List<BudgetPlanItemInput> items;

  const BudgetPlanInput({
    required this.name,
    this.notes = '',
    required this.currency,
    this.items = const [],
  });

  Map<String, dynamic> toJson() => {
        'name': name,
        'notes': notes,
        'currency': currency,
        'items': items.map((i) => i.toJson()).toList(),
      };
}
