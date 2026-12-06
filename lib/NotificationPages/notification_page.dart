// notification_page.dart

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../CaseRelatedPages/CaseDetailsPage.dart';
import '../CaseRelatedPages/case_model.dart';
import '../CaseRelatedPages/case_service.dart';
import '../ChatRelatedPages/chat_screen.dart';
import '../GroupChat/GroupChatScreen.dart';
import '../ProfilePage/SeeMyProfile.dart';
import 'notification_model.dart';
import 'notification_service.dart';

class NotificationPage extends StatefulWidget {
  const NotificationPage({super.key});

  @override
  State<NotificationPage> createState() => _NotificationPageState();
}

class _NotificationPageState extends State<NotificationPage>
    with SingleTickerProviderStateMixin {
  late final AnimationController _animationController;
  late final Animation<double> _fadeAnimation;

  @override
  void initState() {
    super.initState();
    _animationController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 500),
    );
    _fadeAnimation =
        Tween<double>(begin: 0, end: 1).animate(_animationController);
    _animationController.forward();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final service =
          Provider.of<NotificationService>(context, listen: false);
      service.setContext(context);
      // connectWebSocket() is idempotent now — if main.dart already opened
      // it, this returns immediately without opening a second socket.
      service.connectWebSocket().then((ok) {
        if (!ok) service.loadUnreadNotifications();
      });
    });
  }

  @override
  void dispose() {
    _animationController.dispose();
    super.dispose();
  }

  String _formatTime(DateTime timestamp) {
    final diff = DateTime.now().difference(timestamp);
    if (diff.inDays > 7) return '${diff.inDays ~/ 7} সপ্তাহ আগে';
    if (diff.inDays > 0) return '${diff.inDays} দিন আগে';
    if (diff.inHours > 0) return '${diff.inHours} ঘন্টা আগে';
    if (diff.inMinutes > 0) return '${diff.inMinutes} মিনিট আগে';
    return 'এখনই';
  }

  // ─────────── ONE navigation handler used by tap AND check-button ───────────
  Future<void> _handleNotificationTap(
    NotificationService service,
    NotificationModel notification,
  ) async {
    if (notification.isRead) return;
    await service.markAsRead(notification.id);

    final destinations = notification.destinations;
    if (destinations.isEmpty) return;
    if (!mounted) return;

    final className = destinations.last;
    final params = notification.params;

    if (className == 'SeeMyProfile' || className == 'ProfilePage') {
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const SeeMyProfile()),
      );
    } else if (className == 'CaseDetailsPage') {
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString('jwt_token');
      final caseId = params['caseId'];
      if (token == null || caseId == null) return;
      try {
        final CaseModel caseModel =
            await CaseService(token).findById(caseId);
        if (!mounted) return;
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => CaseDetailsPage(
              caseModel: caseModel,
              userId: caseModel.userId,
              onDeleted: () => setState(() {}),
            ),
          ),
        );
      } catch (e) {
        debugPrint('❌ Failed to open case: $e');
      }
    } else if (className == 'ChatScreen') {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => ChatScreen(
            currentUser: params['currentUser'],
            otherUser: params['otherUser'],
            myName: params['myName'],
            othersName: params['othersName'],
          ),
        ),
      );
    } else if (className == 'GroupChatScreen') {
      final groupId = params['groupId'];
      final groupName = params['groupName'];
      final currentUserId = params['currentUserId'];
      final currentUserName = params['currentUserName'];
      if (groupId == null || currentUserId == null) return;
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => GroupChatScreen(
            groupId: groupId,
            groupName: groupName ?? 'Group',
            currentUserId: currentUserId,
            currentUserName: currentUserName ?? '',
            isAdmin: false,
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('নোটিফিকেশন'),
        backgroundColor: Colors.green,
        elevation: 0,
        centerTitle: true,
        actions: [
          Consumer<NotificationService>(
            builder: (context, service, _) => Padding(
              padding: const EdgeInsets.only(right: 16),
              child: Row(
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: service.isConnected
                          ? Colors.lightGreenAccent
                          : Colors.redAccent,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    service.isConnected ? 'লাইভ' : 'অফলাইন',
                    style: const TextStyle(fontSize: 12),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
      body: Consumer<NotificationService>(
        builder: (context, service, _) {
          if (service.isLoading && service.notifications.isEmpty) {
            return const Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  CircularProgressIndicator(
                    valueColor: AlwaysStoppedAnimation<Color>(Colors.green),
                  ),
                  SizedBox(height: 16),
                  Text('নোটিফিকেশন লোড হচ্ছে...'),
                ],
              ),
            );
          }

          if (service.notifications.isEmpty) {
            return RefreshIndicator(
              onRefresh: () => service.loadUnreadNotifications(),
              color: Colors.green,
              child: ListView(
                children: [
                  const SizedBox(height: 120),
                  Icon(Icons.notifications_none,
                      size: 80, color: Colors.grey[400]),
                  const SizedBox(height: 16),
                  Center(
                    child: Text(
                      'কোনো নোটিফিকেশন নেই',
                      style:
                          TextStyle(fontSize: 18, color: Colors.grey[600]),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Center(
                    child: Text(
                      'নতুন নোটিফিকেশন এখানে দেখাবে',
                      style:
                          TextStyle(fontSize: 14, color: Colors.grey[500]),
                    ),
                  ),
                ],
              ),
            );
          }

          return RefreshIndicator(
            onRefresh: () => service.loadUnreadNotifications(),
            color: Colors.green,
            child: ListView.builder(
              padding: const EdgeInsets.symmetric(vertical: 8),
              itemCount: service.notifications.length,
              itemBuilder: (context, index) {
                final notification = service.notifications[index];
                return FadeTransition(
                  opacity: _fadeAnimation,
                  child: SlideTransition(
                    position: Tween<Offset>(
                      begin: const Offset(1, 0),
                      end: Offset.zero,
                    ).animate(CurvedAnimation(
                      parent: _animationController,
                      curve: Interval(
                        (index * 0.05).clamp(0.0, 1.0),
                        1.0,
                        curve: Curves.easeOut,
                      ),
                    )),
                    child: Dismissible(
                      key: Key(notification.id),
                      direction: DismissDirection.endToStart,
                      background: Container(
                        margin: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 4),
                        decoration: BoxDecoration(
                          color: Colors.red,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        alignment: Alignment.centerRight,
                        padding: const EdgeInsets.only(right: 20),
                        child: const Icon(Icons.delete,
                            color: Colors.white, size: 28),
                      ),
                      onDismissed: (_) =>
                          service.deleteNotification(notification.id),
                      child: Card(
                        margin: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 4),
                        elevation: 2,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 8),
                          leading: CircleAvatar(
                            backgroundColor: notification.isRead
                                ? Colors.grey.shade200
                                : Colors.green.shade100,
                            child: Icon(
                              Icons.notifications_active,
                              color: notification.isRead
                                  ? Colors.grey.shade600
                                  : Colors.green.shade700,
                            ),
                          ),
                          title: Text(
                            notification.message,
                            style: TextStyle(
                              fontWeight: notification.isRead
                                  ? FontWeight.normal
                                  : FontWeight.bold,
                              fontSize: 15,
                            ),
                          ),
                          subtitle: Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              _formatTime(notification.timeStamp),
                              style: TextStyle(
                                  fontSize: 12, color: Colors.grey[600]),
                            ),
                          ),
                          trailing: notification.isRead
                              ? null
                              : Container(
                                  decoration: const BoxDecoration(
                                    color: Colors.green,
                                    shape: BoxShape.circle,
                                  ),
                                  child: IconButton(
                                    icon: const Icon(
                                      Icons.check,
                                      color: Colors.white,
                                      size: 18,
                                    ),
                                    onPressed: () =>
                                        _handleNotificationTap(
                                            service, notification),
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints(),
                                  ),
                                ),
                          onTap: () =>
                              _handleNotificationTap(service, notification),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          );
        },
      ),
    );
  }
}