import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:sqflite/sqflite.dart';

import '../database/database_helper.dart';
import '../models/ai_assistant_models.dart';
import '../services/web_storage.dart';

/// Repository lưu trữ bền vững lịch sử hội thoại, bộ nhớ ngữ cảnh và pending proposal
/// của AI Assistant trên SQLite (Android) và WebStorage (Web / Test fallback).
class AiChatRepository {
  final DatabaseHelper? _dbHelper;
  final bool _useWebPreview;

  AiChatRepository({
    DatabaseHelper? dbHelper,
    bool useWebPreview = false,
  }) : _dbHelper = dbHelper,
       _useWebPreview = useWebPreview;

  bool get _isTestEnvironment {
    final binding = WidgetsBinding.instance.runtimeType.toString();
    return binding.contains('Test');
  }

  bool get _shouldUseWebStorage {
    if (_useWebPreview || kIsWeb) return true;
    if (_dbHelper == null && _isTestEnvironment) return true;
    return false;
  }

  DatabaseHelper get _resolvedDbHelper => _dbHelper ?? DatabaseHelper.instance;

  /// Tải cuộc hội thoại gần nhất; nếu chưa có thì tạo mới một cuộc hội thoại mặc định.
  /// Không tự ý tạo cuộc hội thoại mới khi đã có sẵn lịch sử.
  Future<AiConversation> loadOrCreateLatestConversation() async {
    if (_shouldUseWebStorage) {
      final list = WebAiChatStorage.loadConversations()
          .map(AiConversation.fromJson)
          .toList()
        ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      if (list.isNotEmpty) {
        return list.first;
      }
      final created = _newConversation();
      WebAiChatStorage.saveConversations([created.toJson()]);
      return created;
    }

    final db = await _resolvedDbHelper.database;
    final convRows = await db.query(
      DatabaseHelper.tableAiConversations,
      orderBy: 'updated_at DESC',
      limit: 1,
    );
    if (convRows.isEmpty) {
      final created = _newConversation();
      await saveConversation(created);
      return created;
    }

    final convRow = convRows.first;
    final convId = convRow['id']?.toString() ?? '';
    final msgRows = await db.query(
      DatabaseHelper.tableAiMessages,
      where: 'conversation_id = ?',
      whereArgs: [convId],
      orderBy: 'sort_order ASC, created_at ASC',
    );

    final messages = msgRows.map((row) {
      final payloadRaw = row['payload_json']?.toString() ?? '{}';
      Map<String, dynamic> payload = {};
      try {
        final decoded = jsonDecode(payloadRaw);
        if (decoded is Map) {
          payload = Map<String, dynamic>.from(decoded);
        }
      } catch (_) {}
      return AiChatMessage.fromJson({
        ...payload,
        'id': row['id']?.toString() ?? '',
        'role': row['role']?.toString() ?? 'assistant',
        'content': row['content']?.toString() ?? '',
        'createdAt': row['created_at']?.toString() ?? '',
      });
    }).toList();

    Map<String, dynamic> contextMap = {};
    try {
      final raw = convRow['context_json']?.toString() ?? '{}';
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        contextMap = Map<String, dynamic>.from(decoded);
      }
    } catch (_) {}

    return AiConversation(
      id: convId,
      title: convRow['title']?.toString() ?? 'Trợ lý học tập',
      summary: convRow['summary']?.toString() ?? '',
      memory: AiConversationMemory.fromJson(contextMap),
      messages: messages,
      createdAt:
          DateTime.tryParse(convRow['created_at']?.toString() ?? '')?.toLocal() ??
              DateTime.now(),
      updatedAt:
          DateTime.tryParse(convRow['updated_at']?.toString() ?? '')?.toLocal() ??
              DateTime.now(),
    );
  }

  /// Lưu toàn bộ trạng thái cuộc hội thoại (tin nhắn, đề xuất chờ xác nhận, summary, memory).
  Future<void> saveConversation(AiConversation conversation) async {
    if (_shouldUseWebStorage) {
      final existing = WebAiChatStorage.loadConversations()
          .map(AiConversation.fromJson)
          .toList();
      final idx = existing.indexWhere((c) => c.id == conversation.id);
      if (idx >= 0) {
        existing[idx] = conversation;
      } else {
        existing.add(conversation);
      }
      WebAiChatStorage.saveConversations(
        existing.map((c) => c.toJson()).toList(),
      );
      return;
    }

    final db = await _resolvedDbHelper.database;
    await db.transaction((txn) async {
      await txn.insert(
        DatabaseHelper.tableAiConversations,
        {
          'id': conversation.id,
          'title': conversation.title,
          'summary': conversation.summary,
          'context_json': jsonEncode(conversation.memory.toJson()),
          'created_at': conversation.createdAt.toUtc().toIso8601String(),
          'updated_at': conversation.updatedAt.toUtc().toIso8601String(),
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );

      await txn.delete(
        DatabaseHelper.tableAiMessages,
        where: 'conversation_id = ?',
        whereArgs: [conversation.id],
      );

      for (var i = 0; i < conversation.messages.length; i++) {
        final m = conversation.messages[i];
        await txn.insert(
          DatabaseHelper.tableAiMessages,
          {
            'id': m.id,
            'conversation_id': conversation.id,
            'role': m.role.name,
            'content': m.content,
            'created_at': m.createdAt.toUtc().toIso8601String(),
            'payload_json': jsonEncode(m.toPayloadJson()),
            'sort_order': i,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    });
  }

  /// Chủ động tạo cuộc hội thoại mới khi người dùng chọn chức năng "Hội thoại mới".
  Future<AiConversation> startNewConversation() async {
    final created = _newConversation();
    await saveConversation(created);
    return created;
  }

  /// Xóa tin nhắn và bộ nhớ của một cuộc hội thoại (giữ lại vỏ hội thoại sạch).
  Future<AiConversation> clearConversation(AiConversation conversation) async {
    final cleared = AiConversation(
      id: conversation.id,
      title: 'Trợ lý học tập',
      summary: '',
      memory: const AiConversationMemory(),
      messages: const [],
      createdAt: conversation.createdAt,
      updatedAt: DateTime.now(),
    );
    await saveConversation(cleared);
    return cleared;
  }

  AiConversation _newConversation() {
    final now = DateTime.now();
    return AiConversation(
      id: 'conv_${now.microsecondsSinceEpoch}',
      title: 'Trợ lý học tập',
      createdAt: now,
      updatedAt: now,
    );
  }
}
