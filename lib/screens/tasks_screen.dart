import 'dart:math';

import 'package:confetti/confetti.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/task.dart';
import '../state/tasks_controller.dart';
import '../utils/app_events.dart';
import '../widgets/item_tile.dart';
import 'add_edit_screen.dart';
import 'calendar_screen.dart';
import 'meter_stats_screen.dart';

/// Экран «Дела».
///
/// Данные и правила живут в [TasksController]; экран только рисует
/// состояние и прокидывает действия — так его проще тестировать.
class TasksScreen extends StatefulWidget {
  const TasksScreen({super.key});

  @override
  State<TasksScreen> createState() => _TasksScreenState();
}

class _TasksScreenState extends State<TasksScreen>
    with SingleTickerProviderStateMixin {
  late final TasksController _controller;
  late final TabController _tabController;
  late final ConfettiController _confettiController;

  @override
  void initState() {
    super.initState();
    _controller = TasksController();
    _tabController = TabController(length: 4, vsync: this);
    _confettiController = ConfettiController(
      duration: const Duration(seconds: 2),
    );
    AppEvents.dataVersion.addListener(_onDataChanged);
    _controller.load();
  }

  @override
  void dispose() {
    AppEvents.dataVersion.removeListener(_onDataChanged);
    _tabController.dispose();
    _confettiController.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _onDataChanged() {
    _controller.load();
  }

  Future<void> _openAddEdit({Task? task}) async {
    if (_controller.categories.isEmpty) {
      _showMessage('Сначала добавьте категорию в настройках');
      return;
    }

    final result = await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => AddEditScreen(
          type: 'task',
          item: task,
          categories: _controller.categories,
        ),
      ),
    );
    if (result == true) await _controller.load();
  }

  /// Удаляет выполненные дела, но не трогает счётчики и показания:
  /// их история нужна для графиков коммунальных платежей.
  Future<void> _clearCompleted() async {
    final count = await _controller.countCompletedWithoutMeters();
    if (!mounted) return;

    if (count == 0) {
      _showMessage('Выполненных дел нет (счётчики не удаляются)');
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Очистить выполненные?'),
        content: Text(
          'Будет удалено дел: $count.\n'
          'Счётчики и показания коммунальных услуг останутся.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Отмена'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Удалить', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );

    if (confirmed != true) return;
    await _controller.clearCompleted();
  }

  void _showMessage(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Widget _buildTaskList(TasksController controller, String filter) {
    if (controller.loading) {
      return const Center(child: CircularProgressIndicator());
    }

    final tasks = controller.filtered(filter);
    if (tasks.isEmpty) {
      return Center(
        child: Text(filter == 'today' ? 'На сегодня дел нет! 🎉' : 'Нет дел'),
      );
    }

    return ListView.builder(
      itemCount: tasks.length,
      itemBuilder: (context, index) {
        final task = tasks[index];
        var isOverdue = false;
        if (!task.isCompleted && task.dueDate != null) {
          final due = DateTime.parse(task.dueDate!);
          final today = DateTime.now();
          if (due.isBefore(DateTime(today.year, today.month, today.day))) {
            isOverdue = true;
          }
        }

        var subtitle = '${task.category} • ${task.periodicity}';
        if (task.dueDate != null) {
          subtitle += ' • до ${task.dueDate!.split('-').reversed.join('.')}';
        }
        if (task.dueTime != null) {
          subtitle += ' в ${task.dueTime}';
        }

        return ItemTile(
          title: task.title,
          subtitle: subtitle,
          isCompleted: task.isCompleted,
          isOverdue: isOverdue,
          readingValue: task.readingValue,
          onShowStats: task.readingValue != null
              ? () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) => MeterStatsScreen(
                        taskId: task.id!,
                        taskTitle: task.title,
                      ),
                    ),
                  );
                }
              : null,
          onToggle: () async {
            final becameCompleted = await controller.toggle(task);
            if (becameCompleted) {
              _confettiController.play();
              if (task.readingValue != null) {
                Future.delayed(
                  const Duration(milliseconds: 300),
                  () => _confettiController.play(),
                );
              }
            }
          },
          onEdit: () => _openAddEdit(task: task),
          onDelete: () async {
            await controller.delete(task);
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider<TasksController>.value(
      value: _controller,
      child: Consumer<TasksController>(
        builder: (context, controller, _) {
          return Scaffold(
            appBar: AppBar(
              title: const Text('Список дел'),
              actions: [
                IconButton(
                  icon: const Icon(Icons.calendar_month, color: Colors.teal),
                  tooltip: 'Календарь',
                  onPressed: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => const CalendarScreen(),
                      ),
                    );
                  },
                ),
                IconButton(
                  icon: const Icon(Icons.cleaning_services),
                  tooltip: 'Очистить выполненные',
                  onPressed: controller.hasCompleted ? _clearCompleted : null,
                ),
              ],
              bottom: TabBar(
                controller: _tabController,
                isScrollable: true,
                indicatorColor: Colors.white,
                tabs: const [
                  Tab(text: 'Все'),
                  Tab(text: 'Сегодня'),
                  Tab(text: 'На неделе'),
                  Tab(text: 'Регулярные'),
                ],
              ),
            ),
            body: Stack(
              children: [
                if (controller.error != null)
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(
                      controller.error!,
                      style: const TextStyle(color: Colors.red),
                    ),
                  ),
                TabBarView(
                  controller: _tabController,
                  children: [
                    _buildTaskList(controller, 'all'),
                    _buildTaskList(controller, 'today'),
                    _buildTaskList(controller, 'week'),
                    _buildTaskList(controller, 'regular'),
                  ],
                ),
                Align(
                  alignment: Alignment.topCenter,
                  child: ConfettiWidget(
                    confettiController: _confettiController,
                    blastDirectionality: BlastDirectionality.explosive,
                    shouldLoop: false,
                    colors: const [
                      Colors.green,
                      Colors.blue,
                      Colors.pink,
                      Colors.orange,
                      Colors.purple,
                    ],
                    createParticlePath: drawStar,
                  ),
                ),
              ],
            ),
            floatingActionButton: FloatingActionButton(
              child: const Icon(Icons.add),
              onPressed: () => _openAddEdit(),
            ),
          );
        },
      ),
    );
  }

  Path drawStar(Size size) {
    double degToRad(double deg) => deg * (pi / 180.0);
    const numberOfPoints = 5;
    final halfWidth = size.width / 2;
    final externalRadius = halfWidth;
    final internalRadius = halfWidth / 2.5;
    final degreesPerStep = degToRad(360 / numberOfPoints);
    final halfDegreesPerStep = degreesPerStep / 2;
    final path = Path();
    final fullAngle = degToRad(360);
    path.moveTo(size.width, halfWidth);

    for (double step = 0; step < fullAngle; step += degreesPerStep) {
      path.lineTo(
        halfWidth + externalRadius * cos(step - halfWidth),
        halfWidth + externalRadius * sin(step - halfWidth),
      );
      path.lineTo(
        halfWidth + internalRadius * cos(step + halfDegreesPerStep - halfWidth),
        halfWidth + internalRadius * sin(step + halfDegreesPerStep - halfWidth),
      );
    }
    path.close();
    return path;
  }
}
