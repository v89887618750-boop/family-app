import 'package:flutter/material.dart';

import '../services/weather_service.dart';
import '../utils/app_settings.dart';

/// Карточка «погода сейчас» на главной.
///
/// Город задаётся в настройках вручную — приложение не просит доступ
/// к геолокации. Данные кэшируются (TTL 30 минут), поэтому открытие
/// экрана не тянет сеть каждый раз.
class WeatherCard extends StatefulWidget {
  const WeatherCard({super.key});

  @override
  State<WeatherCard> createState() => _WeatherCardState();
}

class _WeatherCardState extends State<WeatherCard> {
  WeatherSnapshot? _snapshot;
  String? _error;
  bool _loading = true;
  bool _noCity = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool force = false}) async {
    final place = await AppSettings.weatherPlace();
    if (!mounted) return;

    if (place == null) {
      setState(() {
        _noCity = true;
        _loading = false;
      });
      return;
    }

    setState(() {
      _loading = true;
      _error = null;
      _noCity = false;
    });

    try {
      final snapshot = await WeatherService.load(
        city: place.city,
        lat: place.lat,
        lon: place.lon,
        force: force,
      );
      if (!mounted) return;
      setState(() {
        _snapshot = snapshot;
        _loading = false;
      });
    } on WeatherException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Погода недоступна: $e';
        _loading = false;
      });
    }
  }

  String get _timeText {
    final snapshot = _snapshot;
    if (snapshot == null) return '';
    final hour = snapshot.fetchedAt.hour.toString().padLeft(2, '0');
    final minute = snapshot.fetchedAt.minute.toString().padLeft(2, '0');
    return '$hour:$minute';
  }

  @override
  Widget build(BuildContext context) {
    if (_noCity) {
      return const Card(
        child: ListTile(
          leading: Icon(Icons.cloud_outlined, color: Colors.teal),
          title: Text('Погода'),
          subtitle: Text(
            'Укажите город в настройках — покажем погоду здесь и сейчас.',
          ),
        ),
      );
    }

    if (_loading && _snapshot == null) {
      return const Card(
        child: SizedBox(
          height: 92,
          child: Center(child: CircularProgressIndicator()),
        ),
      );
    }

    if (_error != null && _snapshot == null) {
      return Card(
        child: ListTile(
          leading: const Icon(Icons.cloud_off, color: Colors.orange),
          title: const Text('Погода недоступна'),
          subtitle: Text(_error!),
          trailing: IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Повторить',
            onPressed: () => _load(force: true),
          ),
        ),
      );
    }

    final snapshot = _snapshot!;
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
        child: Row(
          children: [
            Text(snapshot.emoji, style: const TextStyle(fontSize: 34)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        snapshot.temperatureText,
                        style: const TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          snapshot.description,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${snapshot.city} · ощущается как ${snapshot.feelsLikeText} · '
                    'ветер ${snapshot.windSpeed.round()} м/с',
                    maxLines: 2,
                    style: const TextStyle(fontSize: 11, color: Colors.grey),
                  ),
                  Text(
                    snapshot.stale
                        ? 'Нет сети · данные на $_timeText'
                        : 'Обновлено в $_timeText',
                    style: TextStyle(
                      fontSize: 10,
                      color: snapshot.stale ? Colors.orange : Colors.grey,
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              icon: const Icon(Icons.refresh, size: 20),
              tooltip: 'Обновить погоду',
              onPressed: _loading ? null : () => _load(force: true),
            ),
          ],
        ),
      ),
    );
  }
}
