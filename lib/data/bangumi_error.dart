class BangumiRequestException implements Exception {
  const BangumiRequestException(this.statusCode);

  final int statusCode;

  bool get isTemporary =>
      statusCode == 429 || (statusCode >= 500 && statusCode <= 599);

  @override
  String toString() => isTemporary
      ? 'Bangumi 服务暂时不可用（HTTP $statusCode），本地记录已保留，请稍后重试'
      : 'Bangumi 请求失败（HTTP $statusCode）';
}
