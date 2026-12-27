import '../../../../core/network/timeout_http_client.dart';
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../services/notification_service.dart';
import '../../../schedules/domain/entities/schedule_entity.dart';
import '../../../schedules/presentation/providers/schedule_dependencies.dart';
import '../../data/datasources/krs_scan_remote_data_source.dart';
import '../../domain/entities/course_entity.dart';
import '../../domain/entities/imported_course_entity.dart';
import '../../domain/repositories/course_repository.dart';
import '../../domain/repositories/krs_scan_repository.dart';
import '../widgets/course_color_picker.dart';
import 'course_dependencies.dart';
import 'krs_import_dependencies.dart';
import 'krs_import_state.dart';

/// Coordinates the scan → review → import flow for KRS photos.
final class KrsImportController extends Notifier<KrsImportState> {
  List<CourseEntity> _savedCourses = const [];

  KrsScanRepository get _scanRepository => ref.read(krsScanRepositoryProvider);

  CourseRepository get _courseRepository => ref.read(courseRepositoryProvider);

  NotificationService get _notifications =>
      ref.read(notificationServiceProvider);

  @override
  KrsImportState build() => const KrsImportState.idle();

  /// Restarts the flow so another photo can be picked.
  void reset() {
    _savedCourses = const [];
    state = const KrsImportState.idle();
  }

  /// Toggles whether one reviewed row will be imported.
  void toggleRow(int index) {
    if (state.status == KrsImportStatus.importing ||
        index < 0 ||
        index >= state.rows.length) {
      return;
    }
    final rows = [...state.rows];
    rows[index] = rows[index].copyWith(selected: !rows[index].selected);
    state = KrsImportState.review(rows);
  }

  /// Replace a reviewed result before writing any course or schedule.
  void updateRow(int index, ImportedCourseEntity course) {
    if (state.status == KrsImportStatus.importing ||
        index < 0 ||
        index >= state.rows.length) {
      return;
    }
    final rows = [...state.rows];
    final row = rows[index];
    rows[index] = KrsImportRow(
      course: course,
      selected: row.selected,
      isDuplicate: row.isDuplicate,
    );
    state = KrsImportState.review(_markDuplicates(rows));
  }

  /// Scans the photo and prepares rows for review (duplicates unchecked).
  Future<void> scanImage(File image) async {
    state = const KrsImportState.scanning();
    try {
      final imported = await _scanRepository.scanImage(image);
      _savedCourses = await _courseRepository.getCourses();
      state = KrsImportState.review(
        _markDuplicates([
          for (final course in imported)
            KrsImportRow(course: course, selected: true, isDuplicate: false),
        ]),
      );
    } catch (error) {
      state = KrsImportState.failure(_safeErrorMessage(error));
    }
  }

  /// Imports the selected rows. Returns true when everything selected saved.
  Future<bool> importSelected() async {
    final rows = state.rows;
    final selectedRows = rows.where((row) => row.selected).toList();
    if (state.status == KrsImportStatus.importing || selectedRows.isEmpty) {
      return false;
    }
    for (final row in selectedRows) {
      final credits = row.course.credits;
      if (credits != null && (credits < 1 || credits > 6)) {
        state = KrsImportState.failure(
          'Periksa SKS untuk ${row.course.name}. Masukkan angka 1–6 atau kosongkan.',
          rows: rows,
        );
        return false;
      }
    }
    state = KrsImportState.importing(rows);

    var importedCourses = 0;
    var importedSchedules = 0;
    try {
      final courses = (await _courseRepository.getCourses()).toList();
      final scheduleRepository = ref.read(scheduleRepositoryProvider);
      final schedules =
          selectedRows.any((row) => row.course.meetings.isNotEmpty)
          ? (await scheduleRepository.getSchedules()).toList()
          : <ScheduleEntity>[];
      for (final row in selectedRows) {
        final draft = row.course;
        var course = _findCourse(courses, draft);
        if (course == null) {
          course = await _courseRepository.createCourse(
            name: draft.name,
            code: draft.code,
            credits: draft.credits,
            lecturer: draft.lecturer,
            color:
                courseColorPalette[courses.length % courseColorPalette.length],
          );
          courses.add(course);
          importedCourses++;
        }
        for (final meeting in draft.meetings) {
          if (_hasMeeting(schedules, course.id, meeting)) {
            continue;
          }
          final schedule = await scheduleRepository.createSchedule(
            courseId: course.id,
            dayOfWeek: meeting.dayOfWeek,
            startTime: meeting.startTime,
            endTime: meeting.endTime,
            room: meeting.room,
          );
          schedules.add(schedule);
          importedSchedules++;
          unawaited(
            _notifications.scheduleWeeklyClassReminder(
              scheduleId: schedule.id,
              dayOfWeek: schedule.dayOfWeek,
              startTime: schedule.startTime,
              courseName: course.name,
              room: schedule.room,
            ),
          );
        }
      }
      state = KrsImportState.done(
        importedCourses: importedCourses,
        importedSchedules: importedSchedules,
      );
      return true;
    } catch (error) {
      state = KrsImportState.failure(
        importedCourses == 0 && importedSchedules == 0
            ? _safeErrorMessage(error)
            : 'Sebagian data tersimpan sebelum terjadi kesalahan. '
                  'Coba simpan lagi untuk melanjutkan. ${_safeErrorMessage(error)}',
        rows: rows,
      );
      return false;
    }
  }

  List<KrsImportRow> _markDuplicates(List<KrsImportRow> rows) {
    final codes = {
      for (final course in _savedCourses) ?_normalize(course.code),
    };
    final names = {
      for (final course in _savedCourses) ?_normalize(course.name),
    };
    return [
      for (final row in rows)
        () {
          final code = _normalize(row.course.code);
          final name = _normalize(row.course.name);
          final duplicate = codes.contains(code) || names.contains(name);
          if (code != null) codes.add(code);
          if (name != null) names.add(name);
          return KrsImportRow(
            course: row.course,
            selected: duplicate == row.isDuplicate ? row.selected : !duplicate,
            isDuplicate: duplicate,
          );
        }(),
    ];
  }

  CourseEntity? _findCourse(
    List<CourseEntity> courses,
    ImportedCourseEntity draft,
  ) {
    final code = _normalize(draft.code);
    return (code == null
            ? null
            : courses
                  .where((course) => _normalize(course.code) == code)
                  .firstOrNull) ??
        courses
            .where(
              (course) => _normalize(course.name) == _normalize(draft.name),
            )
            .firstOrNull;
  }

  bool _hasMeeting(
    List<ScheduleEntity> schedules,
    String courseId,
    ImportedMeetingEntity meeting,
  ) => schedules.any(
    (schedule) =>
        schedule.courseId == courseId &&
        schedule.dayOfWeek == meeting.dayOfWeek &&
        schedule.startTime == meeting.startTime &&
        schedule.endTime == meeting.endTime,
  );

  String? _normalize(String? value) {
    final cleaned = value?.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();
    return (cleaned == null || cleaned.isEmpty) ? null : cleaned;
  }

  String _safeErrorMessage(Object error) {
    debugPrint('KRS import error: $error');
    if (error is KrsScanException) {
      return error.message;
    }
    if (isNetworkError(error)) {
      return 'Tidak dapat terhubung ke server. Periksa koneksi internet.';
    }
    return 'Terjadi kesalahan. Coba lagi.';
  }
}
