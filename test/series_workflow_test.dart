import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memory_taker/main.dart';
import 'package:memory_taker/model/watch_entry.dart';

WatchEntry work(
  String id,
  String title, {
  String seriesId = '',
  String seriesName = '',
}) => WatchEntry(
  id: id,
  title: title,
  kind: WatchKind.anime,
  status: WatchStatus.planned,
  seriesId: seriesId,
  seriesName: seriesName,
  updatedAt: DateTime.utc(2026, 12, 1),
);

void main() {
  testWidgets('entry editor preserves series and can create one on save', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    WatchEntry? saved;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                saved = await Navigator.push<WatchEntry>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => EntryEditor(
                      entry: work(
                        'one',
                        '第一季',
                        seriesId: 's1',
                        seriesName: '已有系列',
                      ),
                      seriesOptions: const {'s1': '已有系列'},
                    ),
                  ),
                );
              },
              child: const Text('编辑'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('编辑'));
    await tester.pumpAndSettle();
    expect(find.text('已有系列'), findsOneWidget);
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(saved?.seriesId, 's1');
    expect(saved?.seriesName, '已有系列');

    saved = null;
    await tester.tap(find.text('编辑'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('所属系列'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('新建系列'));
    await tester.pumpAndSettle();
    final field = find.byKey(const ValueKey('new-series-name'));
    expect(tester.widget<TextFormField>(field).initialValue, '第一季');
    await tester.enterText(field, '新系列');
    await tester.tap(find.text('创建'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('移动'));
    await tester.pumpAndSettle();
    expect(saved?.seriesName, '新系列');
    expect(saved?.seriesId, isNotEmpty);
  });

  testWidgets('series picker searches names and confirms a move', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    WatchEntry? saved;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                saved = await Navigator.push<WatchEntry>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => EntryEditor(
                      entry: work(
                        'one',
                        '作品',
                        seriesId: 's1',
                        seriesName: '旧系列',
                      ),
                      seriesOptions: const {'s1': '旧系列', 's2': '新系列'},
                    ),
                  ),
                );
              },
              child: const Text('编辑'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('编辑'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('所属系列'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('series-picker-search')),
      '新',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('新系列'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.text('移动作品到其他系列？'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(saved, isNull);
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('移动'));
    await tester.pumpAndSettle();
    expect(saved?.seriesId, 's2');
  });

  testWidgets('other-series works are muted but remain movable', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SeriesEditResult? saved;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                saved = await Navigator.push<SeriesEditResult>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => SeriesEditorPage(
                      entries: [
                        work('free', '未分组'),
                        work(
                          'taken',
                          '已分组',
                          seriesId: 'old',
                          seriesName: '旧系列',
                        ),
                      ],
                    ),
                  ),
                );
              },
              child: const Text('创建'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('创建'));
    await tester.pumpAndSettle();
    expect(find.text('旧系列'), findsOneWidget);
    final muted = tester.widget<Opacity>(
      find.ancestor(of: find.text('已分组'), matching: find.byType(Opacity)).first,
    );
    expect(muted.opacity, lessThan(1));
    await tester.enterText(find.byType(TextField).first, '新系列');
    await tester.tap(find.text('只看未加入'));
    await tester.pumpAndSettle();
    expect(find.text('未分组'), findsOneWidget);
    expect(find.text('已分组'), findsNothing);
    await tester.tap(find.text('只看未加入'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('已分组'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('保存系列'));
    await tester.pumpAndSettle();
    expect(find.text('移动作品到其他系列？'), findsOneWidget);
    await tester.tap(find.text('移动'));
    await tester.pumpAndSettle();
    expect(saved?.ids, {'taken'});
  });
}
