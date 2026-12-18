import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/haptics.dart';
import '../../core/models.dart';
import '../../core/parent_control.dart';
import '../../core/providers.dart';

/// Where the Limits screen's changes go: this phone's settings, or (on a parent's phone) a child's.
abstract class LimitsEditor {
  /// True when editing another phone's limits from a parent's phone.
  bool get remote;

  Future<void> set(Map<String, Object?> values);

  Future<void> setSchedules(List<Schedule> schedules) => set({'schedules': jsonEncode(schedules.map((s) => s.toJson()).toList())});

  Future<void> setAppBudgets(Map<String, int> budgets) => set({'appBudgets': jsonEncode(budgets)});
}

class _LocalEditor extends LimitsEditor {
  final Ref ref;
  _LocalEditor(this.ref);

  @override
  bool get remote => false;

  @override
  Future<void> set(Map<String, Object?> values) => ref.read(configProvider.notifier).set(values);
}

/// A child's phone, edited from the parent's phone.
class ChildLimitsEditor extends LimitsEditor {
  final ParentControlRepo repo;
  final String childUid;
  ChildLimitsEditor(this.repo, this.childUid);

  @override
  bool get remote => true;

  @override
  Future<void> set(Map<String, Object?> values) {
    Haptics.tick();
    return repo.setChildConfig(childUid, values);
  }
}

/// This phone by default; the managed-device screen overrides it for a child's phone.
final limitsEditorProvider = Provider<LimitsEditor>((ref) => _LocalEditor(ref));
