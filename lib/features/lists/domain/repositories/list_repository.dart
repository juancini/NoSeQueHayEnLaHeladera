import '../entities/shopping_list.dart';

abstract interface class ListRepository {
  /// Private lists and the ones of the household, from the oldest.
  Stream<List<ShoppingList>> watchLists();

  /// A list is private unless [shared], which needs a household.
  Future<ShoppingList> createList(
    String name, {
    required ListColor color,
    required bool shared,
    required bool restocks,
  });
  Future<void> renameList(String id, String name);
  Future<void> changeColor(String id, ListColor color);

  /// Gives a private list to the household. It can't be taken back, as the
  /// other phones will have it.
  Future<ShoppingList> shareList(String id);

  /// Deletes it with its products, for the whole household if it is shared.
  Future<void> deleteList(String id);

  /// The list that was open the last time.
  Future<String?> openListId();
  Future<void> saveOpenListId(String id);
}
