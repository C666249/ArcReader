/// Small, verified title index. These are publisher links, not download URLs.
class ArcPublisherBook {
  const ArcPublisherBook(
    this.title,
    this.author,
    this.edition,
    this.address, {
    this.aliases = const [],
  });

  final String title;
  final String author;
  final String edition;
  final String address;
  final List<String> aliases;

  static const titles = [
    ArcPublisherBook(
      '仙逆',
      '耳根',
      '纵横中文网 · 简中',
      'https://m.zongheng.com/book/1501652',
    ),
    ArcPublisherBook(
      '诡秘之主',
      '爱潜水的乌贼',
      '起点中文网 · 简中',
      'https://www.qidian.com/book/1010868264/',
      aliases: ['詭秘之主', 'Lord of Mysteries'],
    ),
    ArcPublisherBook(
      '道诡异仙',
      '狐尾的笔',
      '得间免费小说 · 平台阅读',
      'https://staticm.idejian.com/book/13364060',
    ),
    ArcPublisherBook(
      '求魔',
      '耳根',
      '得间免费小说 · 平台阅读',
      'https://www.idejian.com/book/12385364/',
    ),
    ArcPublisherBook(
      '诡秘之主',
      '爱潜水的乌贼',
      '得间免费小说 · 平台阅读',
      'https://www.idejian.com/book/12380864/',
    ),
    ArcPublisherBook(
      '蛊真人',
      '蛊真人',
      'WebNovel · 英译',
      'https://www.webnovel.com/book/7996858406002505/',
      aliases: ['蠱真人', 'Reverend Insanity'],
    ),
  ];
}
