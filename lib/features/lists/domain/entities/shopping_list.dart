/// Color of the paper of a list.
enum ListColor {
  pink,
  mint,
  blue,
  yellow,
  lilac;

  /// The one to suggest for a new list, so that they look different.
  static ListColor leastUsedIn(Iterable<ShoppingList> lists) {
    int uses(ListColor color) =>
        lists.where((list) => list.color == color).length;
    return values.reduce((a, b) => uses(b) < uses(a) ? b : a);
  }
}

class ShoppingList {
  const ShoppingList({
    required this.id,
    required this.householdId,
    required this.name,
    required this.color,
    required this.restocks,
  });

  final String id;

  /// The household that shares it, or null while it is private.
  final String? householdId;
  final String name;
  final ListColor color;

  /// Whether its products run out again after buying them. Otherwise they are
  /// bought once, like gifts.
  final bool restocks;

  /// Nobody else sees a private list. Its owner can save it in their account,
  /// encrypted.
  bool get isPrivate => householdId == null;

  factory ShoppingList.fromMap(Map<String, Object?> row) => ShoppingList(
        id: row['id']! as String,
        householdId: row['household_id'] as String?,
        name: row['name']! as String,
        // A newer version may have more colors.
        color: ListColor.values.asNameMap()[row['color']] ?? ListColor.pink,
        restocks: row['restocks'] != 0,
      );
}
