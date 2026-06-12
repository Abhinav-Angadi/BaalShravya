class AwarenessContentModel {
  final String id;
  final String title;
  final String body;
  final String? titleKn;   // Kannada title
  final String? bodyKn;    // Kannada body
  final String? imageUrl;
  final String? createdAt;

  const AwarenessContentModel({
    required this.id,
    required this.title,
    required this.body,
    this.titleKn,
    this.bodyKn,
    this.imageUrl,
    this.createdAt,
  });

  factory AwarenessContentModel.fromJson(Map<String, dynamic> json) {
    return AwarenessContentModel(
      id: json['id']?.toString() ?? '',
      title: json['title']?.toString() ?? '',
      body: json['body']?.toString() ?? '',
      titleKn: json['title_kn']?.toString(),
      bodyKn: json['body_kn']?.toString(),
      imageUrl: json['image_url']?.toString(),
      createdAt: json['created_at']?.toString(),
    );
  }

  // returns the right title based on locale
  String localizedTitle(String languageCode) {
    if (languageCode == 'kn' && titleKn != null && titleKn!.isNotEmpty) {
      return titleKn!;
    }
    return title;
  }

  // returns the right body based on locale
  String localizedBody(String languageCode) {
    if (languageCode == 'kn' && bodyKn != null && bodyKn!.isNotEmpty) {
      return bodyKn!;
    }
    return body;
  }
}