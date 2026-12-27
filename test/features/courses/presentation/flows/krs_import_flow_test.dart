// Flow test: scan a KRS photo → review rows (duplicates unchecked) →
// import selected rows into courses + schedules with weekly reminders.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:campusmate/core/ai/gemini_client.dart';
import 'package:campusmate/core/config/environment_config.dart';
import 'package:campusmate/core/network/supabase_provider.dart';
import 'package:campusmate/features/courses/data/datasources/krs_scan_remote_data_source.dart';
import 'package:campusmate/features/courses/domain/entities/course_entity.dart';
import 'package:campusmate/features/courses/domain/entities/imported_course_entity.dart';
import 'package:campusmate/features/courses/domain/repositories/course_repository.dart';
import 'package:campusmate/features/courses/domain/repositories/krs_scan_repository.dart';
import 'package:campusmate/features/courses/presentation/providers/course_dependencies.dart';
import 'package:campusmate/features/courses/presentation/pages/krs_import_page.dart';
import 'package:campusmate/features/courses/presentation/providers/krs_import_dependencies.dart';
import 'package:campusmate/features/courses/presentation/providers/krs_import_state.dart';
import 'package:campusmate/features/schedules/domain/entities/schedule_entity.dart';
import 'package:campusmate/features/schedules/domain/repositories/schedule_repository.dart';
import 'package:campusmate/features/schedules/presentation/providers/schedule_dependencies.dart';
import 'package:campusmate/services/notification_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

final class FakeScanRepository implements KrsScanRepository {
  FakeScanRepository(this.results);

  final List<ImportedCourseEntity> results;

  @override
  Future<List<ImportedCourseEntity>> scanImage(File image) async => results;
}

final class InMemoryCourseRepository implements CourseRepository {
  final courses = <CourseEntity>[];
  var _seq = 0;

  @override
  Future<List<CourseEntity>> getCourses() async => List.of(courses);

  @override
  Future<CourseEntity> createCourse({
    required String name,
    String? code,
    int? credits,
    String? lecturer,
    required String color,
  }) async {
    final course = CourseEntity(
      id: 'course-${++_seq}',
      name: name,
      code: code,
      credits: credits,
      lecturer: lecturer,
      color: color,
    );
    courses.add(course);
    return course;
  }

  @override
  Future<CourseEntity> updateCourse({
    required String id,
    required String name,
    String? code,
    int? credits,
    String? lecturer,
    required String color,
  }) => throw UnimplementedError();

  @override
  Future<void> deleteCourse(String id) => throw UnimplementedError();
}

final class InMemoryScheduleRepository implements ScheduleRepository {
  final schedules = <ScheduleEntity>[];
  bool failNextCreate = false;
  var _seq = 0;

  @override
  Future<List<ScheduleEntity>> getSchedules() async => List.of(schedules);

  @override
  Future<List<ScheduleConflictEntity>> checkConflict({
    required int dayOfWeek,
    required String startTime,
    required String endTime,
    String? excludeScheduleId,
  }) async => const [];

  @override
  Future<ScheduleEntity> createSchedule({
    required String courseId,
    required int dayOfWeek,
    required String startTime,
    required String endTime,
    String? room,
  }) async {
    if (failNextCreate) {
      failNextCreate = false;
      throw const SocketException('Koneksi uji terputus.');
    }
    final schedule = ScheduleEntity(
      id: 'schedule-${++_seq}',
      courseId: courseId,
      dayOfWeek: dayOfWeek,
      startTime: startTime,
      endTime: endTime,
      room: room,
    );
    schedules.add(schedule);
    return schedule;
  }

  @override
  Future<ScheduleEntity> updateSchedule({
    required String id,
    required String courseId,
    required int dayOfWeek,
    required String startTime,
    required String endTime,
    String? room,
  }) => throw UnimplementedError();

  @override
  Future<void> deleteSchedule(String id) => throw UnimplementedError();
}

const _photoDirectory = 'test/fixtures/krs';
const _syntheticKrs = <Map<String, Object>>[
  {
    'kode': 'IF101',
    'nama': 'Dasar Pemrograman',
    'sks': 3,
    'pertemuan': [
      {
        'hari': 1,
        'jam_mulai': '08:00',
        'jam_selesai': '10:30',
        'ruangan': 'Lab A',
      },
    ],
  },
  {
    'kode': 'IF102',
    'nama': 'Basis Data',
    'sks': 3,
    'pertemuan': [
      {
        'hari': 2,
        'jam_mulai': '10:00',
        'jam_selesai': '12:30',
        'ruangan': 'Ruang 203',
      },
    ],
  },
  {
    'kode': 'IF103',
    'nama': 'Jaringan Komputer',
    'sks': 2,
    'pertemuan': [
      {
        'hari': 4,
        'jam_mulai': '13:00',
        'jam_selesai': '14:40',
        'ruangan': 'Lab B',
      },
    ],
  },
];

GeminiKrsScanDataSource _scannerFor(
  File photo,
  List<Map<String, Object>> result,
) {
  return GeminiKrsScanDataSource(
    client: GeminiClient(
      endpoint: Uri.parse('https://example.invalid/functions/v1/gemini'),
      publishableKey: 'fixture',
      accessToken: () => 'fixture',
      client: MockClient((request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(base64Decode(body['image'] as String), photo.readAsBytesSync());
        expect(body['mimeType'], 'image/jpeg');
        return http.Response(
          jsonEncode({
            'candidates': [
              {
                'content': {
                  'parts': [
                    {'text': jsonEncode(result)},
                  ],
                },
              },
            ],
          }),
          200,
        );
      }),
    ),
  );
}

final class RecordingNotificationService implements NotificationService {
  final scheduledIds = <String>[];

  @override
  Future<bool> initialize() async => true;

  @override
  Future<void> scheduleWeeklyClassReminder({
    required String scheduleId,
    required int dayOfWeek,
    required String startTime,
    required String courseName,
    String? room,
    int minutesBefore = 30,
  }) async {
    scheduledIds.add(scheduleId);
  }

  @override
  Future<void> cancelScheduleReminder(String scheduleId) async {}

  @override
  Future<void> scheduleTaskReminders({
    required String taskId,
    required String title,
    String? courseName,
    required DateTime deadline,
  }) async {}

  @override
  Future<void> cancelTaskReminders(String taskId) async {}
}

void main() {
  const kriptografi = ImportedCourseEntity(
    name: 'KRIPTOGRAFI',
    code: 'CW6552022431',
    credits: 2,
    lecturer: 'DESI ANGGREANI, S.kom.,MT',
    meetings: [
      ImportedMeetingEntity(
        dayOfWeek: 2,
        startTime: '07:30',
        endTime: '09:00',
        room: 'KB3.1',
      ),
    ],
  );
  const praktikum = ImportedCourseEntity(
    name: 'PRAKTIKUM PEMROGRAMAN WEB',
    credits: 1,
  );
  const basisData = ImportedCourseEntity(
    name: 'SISTEM BASIS DATA MODERN',
    code: 'CW6552022433',
    credits: 2,
    meetings: [
      ImportedMeetingEntity(dayOfWeek: 1, startTime: '15:00', endTime: '16:30'),
    ],
  );

  late InMemoryCourseRepository courseRepository;
  late InMemoryScheduleRepository scheduleRepository;
  late RecordingNotificationService notifications;

  ProviderContainer buildContainer(
    List<ImportedCourseEntity> scanResults, {
    KrsScanRemoteDataSource? scanner,
  }) {
    final container = ProviderContainer(
      overrides: [
        if (scanner == null)
          krsScanRepositoryProvider.overrideWithValue(
            FakeScanRepository(scanResults),
          )
        else
          krsScanDataSourceProvider.overrideWithValue(scanner),
        courseRepositoryProvider.overrideWithValue(courseRepository),
        scheduleRepositoryProvider.overrideWithValue(scheduleRepository),
        notificationServiceProvider.overrideWithValue(notifications),
        environmentConfigProvider.overrideWithValue(
          const EnvironmentConfig(
            supabaseUrl: 'https://example.invalid',
            supabaseAnonKey: 'fixture',
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  setUp(() {
    courseRepository = InMemoryCourseRepository();
    scheduleRepository = InMemoryScheduleRepository();
    notifications = RecordingNotificationService();
  });

  test('full flow: scan → review → import courses and schedules', () async {
    final container = buildContainer([kriptografi, praktikum, basisData]);
    final controller = container.read(krsImportControllerProvider.notifier);

    await controller.scanImage(File('krs.jpg'));

    var state = container.read(krsImportControllerProvider);
    expect(state.status, KrsImportStatus.review);
    expect(state.rows, hasLength(3));
    expect(state.rows.every((row) => row.selected), isTrue);
    expect(state.selectedCount, 3);

    // Deselect the praktikum row.
    controller.toggleRow(1);
    state = container.read(krsImportControllerProvider);
    expect(state.selectedCount, 2);

    final success = await controller.importSelected();

    expect(success, isTrue);
    state = container.read(krsImportControllerProvider);
    expect(state.importedCourses, 2);
    expect(state.importedSchedules, 2);
    expect(courseRepository.courses.map((c) => c.name), [
      'KRIPTOGRAFI',
      'SISTEM BASIS DATA MODERN',
    ]);
    // Courses get distinct palette colors.
    expect(courseRepository.courses.map((c) => c.color).toSet(), hasLength(2));
    expect(scheduleRepository.schedules, hasLength(2));
    expect(scheduleRepository.schedules.first.room, 'KB3.1');
    // Weekly reminders registered for each imported schedule.
    expect(notifications.scheduledIds, hasLength(2));
  });

  test('marks existing courses as duplicates and deselects them', () async {
    await courseRepository.createCourse(
      name: 'Kriptografi',
      code: 'cw6552022431',
      color: '#4A90D9',
    );
    final container = buildContainer([kriptografi, basisData]);
    final controller = container.read(krsImportControllerProvider.notifier);

    await controller.scanImage(File('krs.jpg'));

    final state = container.read(krsImportControllerProvider);
    expect(state.rows, hasLength(2));
    // Duplicate by code (case-insensitive) is deselected.
    expect(state.rows.first.isDuplicate, isTrue);
    expect(state.rows.first.selected, isFalse);
    expect(state.rows.last.isDuplicate, isFalse);
    expect(state.rows.last.selected, isTrue);
  });

  test('importSelected without selection does nothing', () async {
    final container = buildContainer([kriptografi]);
    final controller = container.read(krsImportControllerProvider.notifier);
    await controller.scanImage(File('krs.jpg'));
    controller.toggleRow(0);

    final success = await controller.importSelected();

    expect(success, isFalse);
    expect(courseRepository.courses, isEmpty);
  });

  test(
    'nama sama dengan kode berbeda tetap menjadi mata kuliah terpisah',
    () async {
      await courseRepository.createCourse(
        name: 'Praktikum',
        code: 'IF110',
        color: '#4A90D9',
      );
      final container = buildContainer([
        const ImportedCourseEntity(name: 'Praktikum', code: 'IF120'),
        const ImportedCourseEntity(name: 'Praktikum'),
      ]);
      final controller = container.read(krsImportControllerProvider.notifier);
      await controller.scanImage(File('krs.jpg'));

      expect(
        container.read(krsImportControllerProvider).rows.first.isDuplicate,
        isFalse,
      );
      expect(await controller.importSelected(), isTrue);
      expect(courseRepository.courses.map((course) => course.code), [
        'IF110',
        'IF120',
      ]);

      await controller.scanImage(File('krs.jpg'));
      controller.toggleRow(1);
      expect(await controller.importSelected(), isFalse);
      expect(
        container.read(krsImportControllerProvider).errorMessage,
        contains('Koreksi kode mata kuliah'),
      );
      expect(courseRepository.courses, hasLength(2));
    },
  );

  test('foto jelas diteruskan ke adapter dan menyimpan tiga jadwal', () async {
    final photo = File('$_photoDirectory/jelas.jpg');
    final container = buildContainer(
      [],
      scanner: _scannerFor(photo, _syntheticKrs),
    );
    final controller = container.read(krsImportControllerProvider.notifier);

    await controller.scanImage(photo);
    expect(await controller.importSelected(), isTrue);

    expect(courseRepository.courses.map((course) => course.code), [
      'IF101',
      'IF102',
      'IF103',
    ]);
    expect(
      scheduleRepository.schedules.map(
        (s) => (s.dayOfWeek, s.startTime, s.endTime, s.room),
      ),
      [
        (1, '08:00', '10:30', 'Lab A'),
        (2, '10:00', '12:30', 'Ruang 203'),
        (4, '13:00', '14:40', 'Lab B'),
      ],
    );
  });

  test(
    'foto buram tanpa hasil menampilkan saran mengambil foto ulang',
    () async {
      final photo = File('$_photoDirectory/buram.jpg');
      final container = buildContainer([], scanner: _scannerFor(photo, []));
      final controller = container.read(krsImportControllerProvider.notifier);

      await controller.scanImage(photo);

      final state = container.read(krsImportControllerProvider);
      expect(state.status, KrsImportStatus.failure);
      expect(state.errorMessage, contains('Pastikan tabel KRS terlihat jelas'));
      expect(await controller.importSelected(), isFalse);
      expect(courseRepository.courses, isEmpty);
      expect(scheduleRepository.schedules, isEmpty);
    },
  );

  test(
    'retry setelah simpan sebagian dan memilih duplikat tidak membuat baris ganda',
    () async {
      final photo = File('krs.jpg');
      final container = buildContainer([kriptografi, kriptografi]);
      final controller = container.read(krsImportControllerProvider.notifier);
      await controller.scanImage(photo);
      expect(
        container.read(krsImportControllerProvider).rows.last.isDuplicate,
        isTrue,
      );
      expect(
        container.read(krsImportControllerProvider).rows.last.selected,
        isFalse,
      );
      controller.toggleRow(1);

      scheduleRepository.failNextCreate = true;
      expect(await controller.importSelected(), isFalse);
      expect(courseRepository.courses, hasLength(1));
      expect(scheduleRepository.schedules, isEmpty);
      expect(container.read(krsImportControllerProvider).selectedCount, 2);

      expect(await controller.importSelected(), isTrue);
      expect(courseRepository.courses, hasLength(1));
      expect(scheduleRepository.schedules, hasLength(1));
      expect(notifications.scheduledIds, hasLength(1));

      await controller.scanImage(photo);
      controller.toggleRow(0);
      expect(await controller.importSelected(), isTrue);
      expect(courseRepository.courses, hasLength(1));
      expect(scheduleRepository.schedules, hasLength(1));
    },
  );

  testWidgets('foto miring: koreksi nama, hari, dan jam sebelum impor', (
    tester,
  ) async {
    final photo = File('$_photoDirectory/miring.jpg');
    final tiltedResult = [
      {
        ..._syntheticKrs[1],
        'nama': 'Basis D4ta',
        'pertemuan': [
          {
            'hari': 3,
            'jam_mulai': '11:00',
            'jam_selesai': '12:30',
            'ruangan': 'Ruang 203',
          },
        ],
      },
      _syntheticKrs[0],
      _syntheticKrs[2],
    ];
    final container = buildContainer(
      [],
      scanner: _scannerFor(photo, tiltedResult),
    );
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => const Scaffold(body: Text('Mata kuliah')),
        ),
        GoRoute(path: '/krs', builder: (_, _) => const KrsImportPage()),
      ],
    );
    addTearDown(router.dispose);
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = const Size(780, 1688);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final boundary = GlobalKey();
    final demoDirectory = Platform.environment['KRS_DEMO_DIR'];
    if (demoDirectory != null) {
      final file = File(Platform.environment['KRS_DEMO_FONT']!);
      final loader = FontLoader('KrsDemo')
        ..addFont(Future.value(ByteData.sublistView(file.readAsBytesSync())));
      await tester.runAsync(loader.load);
      final icons = File(Platform.environment['KRS_DEMO_ICONS']!);
      final iconLoader = FontLoader('MaterialIcons')
        ..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync())));
      await tester.runAsync(iconLoader.load);
    }
    await tester.pumpWidget(
      RepaintBoundary(
        key: boundary,
        child: UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(
            debugShowCheckedModeBanner: false,
            routerConfig: router,
            theme: ThemeData(
              colorSchemeSeed: const Color(0xFF006874),
              fontFamily: demoDirectory == null ? null : 'KrsDemo',
            ),
          ),
        ),
      ),
    );
    router.push<void>('/krs');
    await tester.pumpAndSettle();
    await tester.runAsync(
      () =>
          container.read(krsImportControllerProvider.notifier).scanImage(photo),
    );
    await tester.pumpAndSettle();
    expect(find.text('Basis D4ta'), findsOneWidget);
    await _captureDemo(tester, boundary, demoDirectory, '01-tinjau.png');

    await tester.tap(find.widgetWithText(TextButton, 'Koreksi').first);
    await tester.pumpAndSettle();
    expect(find.text('Koreksi hasil KRS'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Nama mata kuliah'),
      'Basis Data',
    );
    await tester.tap(find.byType(DropdownButtonFormField<int>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Selasa').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Jam mulai'),
      '10:00',
    );
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await _captureDemo(tester, boundary, demoDirectory, '02-koreksi.png');
    await tester.ensureVisible(find.text('Simpan koreksi'));
    await tester.tap(find.text('Simpan koreksi'));
    await tester.pumpAndSettle();
    expect(find.text('Basis Data'), findsOneWidget);
    expect(find.text('Selasa 10:00–12:30 • Ruang 203'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('krs-import-save')));
    await tester.pumpAndSettle();
    expect(courseRepository.courses.first.name, 'Basis Data');
    expect(scheduleRepository.schedules, hasLength(3));
    expect(scheduleRepository.schedules.first.dayOfWeek, 2);
    expect(scheduleRepository.schedules.first.startTime, '10:00');
  });
}

Future<void> _captureDemo(
  WidgetTester tester,
  GlobalKey boundary,
  String? directory,
  String name,
) async {
  if (directory == null) return;
  await tester.runAsync(() async {
    final repaintBoundary =
        boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await repaintBoundary.toImage(pixelRatio: 2);
    try {
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      await Directory(directory).create(recursive: true);
      await File('$directory/$name').writeAsBytes(png!.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}
