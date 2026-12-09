import 'dart:convert';

const itineraryImportMaxBytes = 1024 * 1024;

Map<String, dynamic> decodeItineraryImport(List<int> bytes, String tripId) {
  if (bytes.isEmpty || bytes.length > itineraryImportMaxBytes) {
    throw const FormatException('請選擇 1 MB 以內的非空白 JSON 檔。');
  }
  final Object? document;
  try {
    document = jsonDecode(utf8.decode(bytes));
  } on FormatException {
    throw const FormatException('讀不到有效的 UTF-8 JSON，請檢查檔案語法和編碼。');
  }
  if (document is! Map<String, dynamic>) {
    throw const FormatException('JSON 根節點必須是物件。');
  }
  if (document['format'] != 'trip-app.itinerary' || document['version'] != 1) {
    throw const FormatException('請使用 Trip App 匯出的 v1 行程 JSON。');
  }
  if (document['trip_id'] != tripId) {
    throw const FormatException('這份 JSON 屬於另一個旅程，無法更新目前的旅程。');
  }
  return document;
}

class ItineraryImportChange {
  const ItineraryImportChange(this.before, this.after);

  final Map<String, dynamic>? before;
  final Map<String, dynamic> after;

  bool get isNew => before == null;
  bool get moved => before != null && before!['day_id'] != after['day_id'];
  bool get reordered =>
      before != null && before!['position'] != after['position'];
}

const itineraryAiPrompt = '''
請在我提供的 Trip App v1 行程 JSON 上修改，最後只輸出有效的 JSON，不加 Markdown。
原樣保留 format、version、trip_id、trip_title、revision，以及每一天的 day_id、date。
保留每個既有景點的 stop_id，不複製、不改 ID。把景點移到別天時，從原本的 stops 移出，
放進目的日期的 stops。調順序時直接調整各天的 stops 陣列順序。
新增景點不要填 stop_id；每個景點都有 title、time、note、badge、map_url。
time 用旅程當地 24 小時制 HH:mm，沒有時間填 null；其他選填欄位也可填 null。
請不要刪除我沒要求調整的景點，不要新增日期，且不要放入邀請、照片或帳號資訊。
''';

const itinerarySample = '''
{
  "format": "trip-app.itinerary",
  "version": 1,
  "trip_id": "11111111-1111-1111-1111-111111111111",
  "trip_title": "虛構的港口散步",
  "revision": "sha256:0000000000000000000000000000000000000000000000000000000000000000",
  "days": [
    {
      "day_id": "22222222-2222-2222-2222-222222222221",
      "date": "2027-03-14",
      "stops": [
        {
          "title": "新增：看夕陽",
          "time": null,
          "note": "沒有排時間",
          "badge": null,
          "map_url": null
        }
      ]
    },
    {
      "day_id": "22222222-2222-2222-2222-222222222222",
      "date": "2027-03-15",
      "stops": [
        {
          "stop_id": "33333333-3333-3333-3333-333333333331",
          "title": "跨日移入：咖啡館",
          "time": "10:15",
          "note": "調整後的時間",
          "badge": "早餐",
          "map_url": "https://example.com/map"
        },
        {
          "stop_id": "33333333-3333-3333-3333-333333333332",
          "title": "排序第二：海邊散步",
          "time": "11:30",
          "note": null,
          "badge": null,
          "map_url": null
        }
      ]
    }
  ]
}
''';
