// lib/ChatRelatedPages/chat_list_screen.dart

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'chat_list_model.dart';
import 'chat_service.dart';
import 'chat_screen.dart';
import 'chat_socket_service.dart';
import '../GroupChat/GroupChatScreen.dart';
import '../GroupChat/GroupChatModels.dart';
import '../GroupChat/GroupChatServices.dart';
import '../GroupChat/GroupChatWebSocket.dart';

/// Register once in `main.dart`:
///   MaterialApp(navigatorObservers: [ChatListRouteObserver.instance], ...)
class ChatListRouteObserver extends RouteObserver<ModalRoute<void>> {
  static final ChatListRouteObserver instance = ChatListRouteObserver._();
  ChatListRouteObserver._();
}

class ChatListScreen extends StatefulWidget {
  final String currentUserId;
  final String currentUserName;

  const ChatListScreen({
    super.key,
    required this.currentUserId,
    required this.currentUserName,
  });

  @override
  State<ChatListScreen> createState() => _ChatListScreenState();
}

class _ChatListScreenState extends State<ChatListScreen>
    with RouteAware, SingleTickerProviderStateMixin {
  // ---------- Tabs ----------
  late final TabController _tabs;

  // ---------- Chats tab ----------
  final TextEditingController _searchChatsCtrl = TextEditingController();
  List<ChatListModel> _all = [];
  bool _isLoadingChats = true;
  String? _errorChats;

  // ---------- All Users tab ----------
  final TextEditingController _searchUsersCtrl = TextEditingController();
  List<ChatListModel> _users = [];
  bool _isLoadingUsers = true;
  String? _errorUsers;

  // ---------- Polling + WS ----------
  Timer? _pollTimer;
  Timer? _debounceTimer;
  static const Duration _pollInterval = Duration(seconds: 5);

  Function(Map<String, dynamic>)? _wsMessageHandler;
  Function(bool)? _wsConnectionHandler;
  Function(GroupMessageModel)? _groupMessageHandler;

  bool _isRefreshingChats = false;
  bool _isRefreshingUsers = false;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 2, vsync: this);
    _attachWebSocket();
    _startPolling();
    _loadChats(showLoading: true);
    _loadUsers(showLoading: true);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route is PageRoute) {
      ChatListRouteObserver.instance.subscribe(this, route);
    }
  }

  @override
  void didPopNext() {
    _loadChats(showLoading: false);
    if (_tabs.index == 1) {
      _loadUsers(showLoading: false);
    }
  }

  @override
  void dispose() {
    ChatListRouteObserver.instance.unsubscribe(this);
    _pollTimer?.cancel();
    _debounceTimer?.cancel();
    _detachWebSocket();
    _searchChatsCtrl.dispose();
    _searchUsersCtrl.dispose();
    _tabs.dispose();
    super.dispose();
  }

  // ==================== WebSocket hook-in ====================

  void _attachWebSocket() {
    _wsMessageHandler = (data) {
      final sender = (data['sender'] ?? '').toString();
      final receiver = (data['receiver'] ?? '').toString();
      if (sender == widget.currentUserId || receiver == widget.currentUserId) {
        _scheduleRefresh();
      }
    };
    ChatWebSocketService().onMessage = _wsMessageHandler;

    _wsConnectionHandler = (connected) {
      if (connected) _scheduleRefresh();
    };
    ChatWebSocketService().onConnectionChanged = _wsConnectionHandler;

    _groupMessageHandler = (_) => _scheduleRefresh();
    GroupChatWebSocket.addMessageListener(_groupMessageHandler!);
  }

  void _detachWebSocket() {
    ChatWebSocketService().onMessage = null;
    ChatWebSocketService().onConnectionChanged = null;
    if (_groupMessageHandler != null) {
      GroupChatWebSocket.removeMessageListener(_groupMessageHandler!);
    }
  }

  void _startPolling() {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(_pollInterval, (_) {
      if (!mounted) return;
      if (_tabs.index == 0) {
        _loadChats(showLoading: false);
      }
    });
  }

  void _scheduleRefresh() {
    _debounceTimer?.cancel();
    _debounceTimer = Timer(const Duration(milliseconds: 500), () {
      if (!mounted) return;
      _loadChats(showLoading: false);
    });
  }

  // ==================== Chats tab loader ====================

  Future<void> _loadChats({bool showLoading = true}) async {
    if (!mounted || _isRefreshingChats) return;
    _isRefreshingChats = true;

    if (showLoading && _all.isEmpty) {
      setState(() {
        _isLoadingChats = true;
        _errorChats = null;
      });
    }

    try {
      final list = await ChatService.seeFullChatList(widget.currentUserId);

      final filtered = list.where((c) {
        if (c.otherUserIdOrGroupId.trim().isEmpty) return false;
        if (!c.isGroup && c.otherUserIdOrGroupId == widget.currentUserId) {
          return false;
        }
        return true;
      }).toList();

      if (!mounted) return;
      setState(() {
        _all = filtered;
        _isLoadingChats = false;
        _errorChats = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoadingChats = false;
        _errorChats = e.toString();
      });
    } finally {
      _isRefreshingChats = false;
    }
  }

  // ==================== All Users tab loader ====================

  /// Loads the directory of every user via the same endpoint your user-panel
  /// uses: `GET /api/chat/users/{userId}`.
  Future<void> _loadUsers({bool showLoading = true}) async {
    if (!mounted || _isRefreshingUsers) return;
    _isRefreshingUsers = true;

    if (showLoading && _users.isEmpty) {
      setState(() {
        _isLoadingUsers = true;
        _errorUsers = null;
      });
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString('jwt_token');
      if (token == null) throw Exception('Not logged in');

      const baseUrl = 'https://ukilchai.abrdns.com/api';
      final uri = Uri.parse('$baseUrl/chat/users/${widget.currentUserId}');

      final response = await http.get(
        uri,
        headers: {
          'Content-Type': 'application/json',
          'Accept': 'application/json',
          'Authorization': 'Bearer $token',
        },
      ).timeout(const Duration(seconds: 20));

      if (response.statusCode != 200) {
        throw Exception('HTTP ${response.statusCode}');
      }

      final decoded = jsonDecode(response.body);
      final List<dynamic> rows = decoded is List ? decoded : const [];

      final List<ChatListModel> out = [];
      for (final raw in rows) {
        if (raw is! Map<String, dynamic>) continue;

        String? otherUserId;
        String? otherUserName;
        String? lastMessage;
        bool read = true;

        final senderInfo = raw['senderInfo'];
        final receiverInfo = raw['receiverInfo'];

        if (senderInfo is Map<String, dynamic>) {
          otherUserId = (senderInfo['receiverId'] ?? '').toString();
          otherUserName =
              (senderInfo['receiverName'] ?? '').toString().trim();
          lastMessage = (senderInfo['message'] ?? '').toString();
          read = senderInfo['readChat'] == true;
        } else if (receiverInfo is Map<String, dynamic>) {
          otherUserId = (receiverInfo['senderId'] ?? '').toString();
          otherUserName =
              (receiverInfo['senderName'] ?? '').toString().trim();
          lastMessage = (receiverInfo['message'] ?? '').toString();
          read = receiverInfo['readChat'] == true;
        }

        if (otherUserId == null || otherUserId.isEmpty) continue;
        if (otherUserId == widget.currentUserId) continue;

        DateTime timeStamp = DateTime.fromMillisecondsSinceEpoch(0);
        final timeStampRaw = raw['timeStamp'];
        if (timeStampRaw != null) {
          try {
            timeStamp = DateTime.parse(timeStampRaw.toString()).toLocal();
          } catch (_) {}
        }

        out.add(ChatListModel(
          id: (raw['id'] ?? '').toString(),
          title: otherUserName?.isNotEmpty == true ? otherUserName! : 'User',
          otherUserIdOrGroupId: otherUserId,
          lastMessage: lastMessage ?? '',
          timeStamp: timeStamp,
          type: 'Chat',
          read: read,
        ));
      }

      // Dedupe by peer id, sort alphabetically (directory feel).
      final byPeer = <String, ChatListModel>{};
      for (final u in out) {
        final existing = byPeer[u.otherUserIdOrGroupId];
        if (existing == null || u.timeStamp.isAfter(existing.timeStamp)) {
          byPeer[u.otherUserIdOrGroupId] = u;
        }
      }
      final deduped = byPeer.values.toList()
        ..sort((a, b) =>
            a.title.toLowerCase().compareTo(b.title.toLowerCase()));

      if (!mounted) return;
      setState(() {
        _users = deduped;
        _isLoadingUsers = false;
        _errorUsers = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoadingUsers = false;
        _errorUsers = e.toString();
      });
    } finally {
      _isRefreshingUsers = false;
    }
  }

  // ==================== Filters ====================

  List<ChatListModel> get _visibleChats {
    final q = _searchChatsCtrl.text.trim().toLowerCase();
    if (q.isEmpty) return _all;
    return _all.where((c) {
      return c.title.toLowerCase().contains(q) ||
          c.lastMessage.toLowerCase().contains(q);
    }).toList();
  }

  List<ChatListModel> get _visibleUsers {
    final q = _searchUsersCtrl.text.trim().toLowerCase();
    if (q.isEmpty) return _users;
    return _users.where((c) => c.title.toLowerCase().contains(q)).toList();
  }

  // ==================== Navigation ====================

  Future<void> _openConversation(ChatListModel item) async {
    if (item.isGroup) {
      bool isAdmin = false;
      try {
        final group = await GroupChatServices()
            .getGroupById(item.otherUserIdOrGroupId);
        isAdmin = (group as dynamic)?.creatorId == widget.currentUserId ||
            ((group as dynamic)?.admins is List &&
                ((group as dynamic).admins as List)
                    .contains(widget.currentUserId));
      } catch (_) {
        isAdmin = false;
      }

      if (!mounted) return;
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => GroupChatScreen(
            groupId: item.otherUserIdOrGroupId,
            groupName: item.title.isEmpty ? 'Group' : item.title,
            currentUserId: widget.currentUserId,
            currentUserName: widget.currentUserName,
            isAdmin: isAdmin,
          ),
        ),
      );
      _loadChats(showLoading: false);
      return;
    }

    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ChatScreen(
          currentUser: widget.currentUserId,
          otherUser: item.otherUserIdOrGroupId,
          othersName: item.title.isEmpty ? 'User' : item.title,
          myName: widget.currentUserName,
          otherUserId: item.otherUserIdOrGroupId,
        ),
      ),
    );
    // Match user-panel behavior: reload both tabs so the new conversation
    // shows up in Chats and stale data is cleared from Users.
    _loadChats(showLoading: false);
    _loadUsers(showLoading: false);
  }

  // ==================== Build ====================

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.grey[100],
      appBar: AppBar(
        title: const Text('Chats'),
        backgroundColor: Colors.green[700],
        foregroundColor: Colors.white,
        elevation: 0,
        bottom: TabBar(
          controller: _tabs,
          indicatorColor: Colors.white,
          indicatorWeight: 3,
          labelColor: Colors.white,
          unselectedLabelColor: Colors.white70,
          labelStyle:
              const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
          onTap: (_) => setState(() {}),
          tabs: const [
            Tab(text: 'Chats'),
            Tab(text: 'All Users'),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: () {
              if (_tabs.index == 0) {
                _loadChats(showLoading: false);
              } else {
                _loadUsers(showLoading: false);
              }
            },
            tooltip: 'Refresh',
          ),
        ],
      ),
      body: TabBarView(
        controller: _tabs,
        children: [
          _buildChatsTab(),
          _buildUsersTab(),
        ],
      ),
    );
  }

  // ==================== Chats tab ====================

  Widget _buildChatsTab() {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
          child: TextField(
            controller: _searchChatsCtrl,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              hintText: 'Search conversations',
              prefixIcon: const Icon(Icons.search),
              filled: true,
              fillColor: Colors.white,
              contentPadding: const EdgeInsets.symmetric(vertical: 0),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(24),
                borderSide: BorderSide.none,
              ),
            ),
          ),
        ),
        Expanded(child: _buildChatsBody()),
      ],
    );
  }

  Widget _buildChatsBody() {
    if (_isLoadingChats && _all.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_errorChats != null && _all.isEmpty) {
      return _buildError(
        title: 'Could not load chats',
        error: _errorChats!,
        onRetry: () => _loadChats(showLoading: true),
      );
    }

    final visible = _visibleChats;
    if (visible.isEmpty) {
      return RefreshIndicator(
        onRefresh: () => _loadChats(showLoading: false),
        child: ListView(
          children: [
            const SizedBox(height: 120),
            Icon(Icons.forum_outlined, size: 64, color: Colors.grey[400]),
            const SizedBox(height: 12),
            Center(
              child: Text(
                _searchChatsCtrl.text.isEmpty
                    ? 'No conversations yet'
                    : 'No matches',
                style: TextStyle(fontSize: 16, color: Colors.grey[600]),
              ),
            ),
          ],
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: () => _loadChats(showLoading: false),
      color: Colors.green[700],
      child: ListView.separated(
        itemCount: visible.length,
        separatorBuilder: (_, __) =>
            const Divider(height: 1, indent: 76, endIndent: 12),
        itemBuilder: (context, index) {
          final item = visible[index];
          return _ConversationTile(
            item: item,
            onTap: () => _openConversation(item),
          );
        },
      ),
    );
  }

  // ==================== All Users tab ====================

  Widget _buildUsersTab() {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
          child: TextField(
            controller: _searchUsersCtrl,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              hintText: 'Search users',
              prefixIcon: const Icon(Icons.search),
              filled: true,
              fillColor: Colors.white,
              contentPadding: const EdgeInsets.symmetric(vertical: 0),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(24),
                borderSide: BorderSide.none,
              ),
            ),
          ),
        ),
        Expanded(child: _buildUsersBody()),
      ],
    );
  }

  Widget _buildUsersBody() {
    if (_isLoadingUsers && _users.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_errorUsers != null && _users.isEmpty) {
      return _buildError(
        title: 'Could not load users',
        error: _errorUsers!,
        onRetry: () => _loadUsers(showLoading: true),
      );
    }

    final visible = _visibleUsers;
    if (visible.isEmpty) {
      return RefreshIndicator(
        onRefresh: () => _loadUsers(showLoading: false),
        child: ListView(
          children: [
            const SizedBox(height: 120),
            Icon(Icons.people_outline, size: 64, color: Colors.grey[400]),
            const SizedBox(height: 12),
            Center(
              child: Text(
                _searchUsersCtrl.text.isEmpty
                    ? 'No users found'
                    : 'No matches',
                style: TextStyle(fontSize: 16, color: Colors.grey[600]),
              ),
            ),
          ],
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: () => _loadUsers(showLoading: false),
      color: Colors.green[700],
      child: ListView.separated(
        itemCount: visible.length,
        separatorBuilder: (_, __) =>
            const Divider(height: 1, indent: 76, endIndent: 12),
        itemBuilder: (context, index) {
          final item = visible[index];
          return _UserDirectoryTile(
            item: item,
            onTap: () => _openConversation(item),
          );
        },
      ),
    );
  }

  Widget _buildError({
    required String title,
    required String error,
    required VoidCallback onRetry,
  }) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.wifi_off, size: 64, color: Colors.red[300]),
            const SizedBox(height: 16),
            Text(
              title,
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: Colors.red[300],
              ),
            ),
            const SizedBox(height: 8),
            Text(
              error,
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.grey[600], fontSize: 12),
            ),
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: onRetry,
              style:
                  ElevatedButton.styleFrom(backgroundColor: Colors.green[700]),
              child: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }
}

// ==================== Chats tab tile ====================

class _ConversationTile extends StatelessWidget {
  final ChatListModel item;
  final VoidCallback onTap;

  const _ConversationTile({required this.item, required this.onTap});

  String _timeAgo(DateTime t) {
    if (t.millisecondsSinceEpoch == 0) return '';
    final diff = DateTime.now().difference(t);
    if (diff.inDays > 7) return DateFormat('MMM d').format(t);
    if (diff.inDays > 0) return '${diff.inDays}d';
    if (diff.inHours > 0) return '${diff.inHours}h';
    if (diff.inMinutes > 0) return '${diff.inMinutes}m';
    return 'now';
  }

  String _avatarInitial() {
    final t = item.title.trim();
    if (t.isEmpty) return item.isGroup ? 'G' : 'U';
    return t[0].toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final unread = !item.read;
    final timeAgo = _timeAgo(item.timeStamp);

    return Material(
      color: Colors.white,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          child: Row(
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  CircleAvatar(
                    radius: 26,
                    backgroundColor: item.isGroup
                        ? Colors.green[100]
                        : Colors.blue[100],
                    child: item.isGroup
                        ? Icon(Icons.group,
                            color: Colors.green[700], size: 26)
                        : Text(
                            _avatarInitial(),
                            style: TextStyle(
                              color: Colors.blue[700],
                              fontWeight: FontWeight.bold,
                              fontSize: 18,
                            ),
                          ),
                  ),
                  if (unread)
                    Positioned(
                      right: -2,
                      top: -2,
                      child: Container(
                        width: 12,
                        height: 12,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: Colors.green[700],
                          border: Border.all(color: Colors.white, width: 2),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            item.title.isEmpty
                                ? (item.isGroup ? 'Group' : 'User')
                                : item.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight:
                                  unread ? FontWeight.w700 : FontWeight.w600,
                              color: Colors.black87,
                            ),
                          ),
                        ),
                        if (timeAgo.isNotEmpty) ...[
                          const SizedBox(width: 8),
                          Text(
                            timeAgo,
                            style: TextStyle(
                              fontSize: 12,
                              color: unread
                                  ? Colors.green[700]
                                  : Colors.grey[500],
                              fontWeight:
                                  unread ? FontWeight.w600 : FontWeight.normal,
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        if (item.isGroup)
                          Padding(
                            padding: const EdgeInsets.only(right: 4),
                            child: Icon(Icons.group,
                                size: 12, color: Colors.green[700]),
                          ),
                        Expanded(
                          child: Text(
                            item.lastMessage.isEmpty
                                ? 'No messages yet'
                                : item.lastMessage,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              color: unread
                                  ? Colors.black87
                                  : Colors.grey[600],
                              fontWeight:
                                  unread ? FontWeight.w500 : FontWeight.normal,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ==================== All Users tab tile ====================

class _UserDirectoryTile extends StatelessWidget {
  final ChatListModel item;
  final VoidCallback onTap;

  const _UserDirectoryTile({required this.item, required this.onTap});

  String _initial() {
    final t = item.title.trim();
    if (t.isEmpty) return 'U';
    return t[0].toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    // This tab is a directory: every user is shown, and tapping always
    // opens the chat screen. We show "Start a new conversation" when there
    // is no prior history.
    final hasConversation = item.lastMessage.isNotEmpty ||
        item.timeStamp.millisecondsSinceEpoch != 0;

    return Material(
      color: Colors.white,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          child: Row(
            children: [
              CircleAvatar(
                radius: 24,
                backgroundColor: Colors.teal[100],
                child: Text(
                  _initial(),
                  style: TextStyle(
                    color: Colors.teal[700],
                    fontWeight: FontWeight.bold,
                    fontSize: 18,
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.title.isEmpty ? 'User' : item.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: Colors.black87,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      hasConversation
                          ? (item.lastMessage.isEmpty
                              ? 'Chat history available'
                              : item.lastMessage)
                          : 'Start a new conversation',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        color: Colors.grey[600],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(Icons.chat_bubble_outline,
                  color: Colors.green[700], size: 20),
            ],
          ),
        ),
      ),
    );
  }
}