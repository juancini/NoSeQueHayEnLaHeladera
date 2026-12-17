class Member {
  const Member({
    required this.id,
    required this.name,
    this.imageSrc,
    this.isMe = false,
  });

  factory Member.fromMap(Map<String, Object?> row, {required String? myId}) =>
      Member(
        id: row['id']! as String,
        name: row['name']! as String,
        imageSrc: row['image_src'] as String?,
        isMe: row['id'] == myId,
      );

  final String id;
  final String name;

  /// Their own drawing, made like the stickers of the products.
  final String? imageSrc;

  /// Whether it is the person of this phone.
  final bool isMe;
}
