part of '../main.dart';

/// Main-screen cards, header and day/night handling.
extension _HomeLook on _DeskState {
  Widget innerTile({required Widget child, VoidCallback? onTap, EdgeInsets? padding}) => Material(
    color: glassTile,
    borderRadius: BorderRadius.circular(15),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: padding ?? const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: child,
      ),
    ),
  );

  Widget railCard(List<Widget> children) => pane(
    Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
    radius: 28,
    padding: const EdgeInsets.all(16),
  );

  Widget cardTitle(IconData icon, String text, {Widget? trailing}) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 0, 0, 10),
    child: SizedBox(
      height: 32,
      child: Row(
        children: [
          Icon(icon, size: 20, color: ink),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: label.copyWith(fontSize: 16, fontWeight: FontWeight.w500),
            ),
          ),
          ?trailing,
        ],
      ),
    ),
  );

  Widget linkTile(String title, String detail, IconData icon, VoidCallback? onTap) => Padding(
    padding: const EdgeInsets.only(top: 6),
    child: innerTile(
      onTap: onTap,
      child: Row(
        children: [
          Icon(icon, size: 20, color: iris),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: label.copyWith(fontSize: 14.5, fontWeight: FontWeight.w500)),
                Text(detail, style: caption, maxLines: 1, overflow: TextOverflow.ellipsis),
              ],
            ),
          ),
          if (onTap != null) Icon(Icons.chevron_right_rounded, size: 18, color: dim),
        ],
      ),
    ),
  );

  Widget weatherCard() {
    final place = ws.place;
    if (place == null) {
      return railCard([
        cardTitle(Icons.wb_cloudy_outlined, 'Your sky'),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
          child: Text(
            'Set your city so the background follows your real sunrise, sunset and weather.',
            style: small,
          ),
        ),
        _wideButton('Set your city', () => unawaited(chooseCity())),
      ]);
    }
    final w = ws.weather;
    String degrees(Object? v) => v is num ? '${v.round()}°' : '–';
    final now = DateTime.now();
    final sun = ws.sunToday(now);
    final nextIsRise = sun != null && (now.isBefore(sun.$1) || now.isAfter(sun.$2));
    Widget stat(String name, String value) => Expanded(
      child: innerTile(
        padding: const EdgeInsets.fromLTRB(12, 9, 6, 9),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(name, style: caption.copyWith(fontSize: 13), maxLines: 1, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 2),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                value,
                style: TextStyle(fontSize: 21, letterSpacing: -.7, color: ink, height: 1.2),
              ),
            ),
          ],
        ),
      ),
    );
    return railCard([
      cardTitle(
        Icons.wb_cloudy_outlined,
        [place['name'], place['country']].where((x) => '$x'.isNotEmpty).join(', '),
        trailing: action(Icons.edit_location_alt_outlined, 'Change city', () => unawaited(chooseCity()), size: 32, color: muted),
      ),
      Row(
        children: [
          stat(weatherName(w?['code']), degrees(w?['temp'])),
          const SizedBox(width: 6),
          stat('Feels like', degrees(w?['feels'])),
          const SizedBox(width: 6),
          stat(
            nextIsRise ? 'Sunrise' : 'Sunset',
            sun == null ? '–' : clock((nextIsRise ? sun.$1 : sun.$2).toIso8601String()),
          ),
        ],
      ),
    ]);
  }

  Widget _wideButton(String text, VoidCallback onTap, {IconData? icon}) => Material(
    color: tone(0xB8FFFFFF, 0x24FFFFFF),
    borderRadius: BorderRadius.circular(14),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 11),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (icon != null) ...[Icon(icon, size: 19, color: ink), const SizedBox(width: 8)],
            Flexible(
              child: Text(
                text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: label.copyWith(fontSize: 14.5, fontWeight: FontWeight.w500),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Future<void> chooseCity() async {
    var query = '';
    var busy = false;
    String? note;
    var found = <Data>[];
    await panel<void>('Your city', (c, u) {
      Future<void> find() async {
        if (query.trim().length < 2) return;
        u(() => busy = true);
        final res = await LocalWeather.searchCities(query);
        if (!c.mounted) return;
        u(() {
          busy = false;
          found = res ?? [];
          note = res == null
              ? 'Could not reach the weather service. Check your connection.'
              : res.isEmpty
              ? 'No city found with that name.'
              : null;
        });
      }

      return [
        Text(
          'Used for your sky, sunset time and weather. Only the city you pick is sent to Open-Meteo.',
          style: small,
        ),
        gap,
        TextField(
          autofocus: true,
          onChanged: (s) => query = s,
          onSubmitted: (_) => unawaited(find()),
          decoration: InputDecoration(
            hintText: 'City name',
            suffixIcon: IconButton(
              tooltip: 'Search',
              onPressed: busy ? null : () => unawaited(find()),
              icon: const Icon(Icons.search_rounded),
            ),
          ),
        ),
        if (busy) ...[gap, const LinearProgressIndicator()],
        if (note != null) ...[gap, Text(note!, style: small)],
        for (final city in found)
          tile(city['name'], city['region'], Icons.location_on_outlined, () {
            Navigator.pop(c);
            ws.setPlace(city);
            applySky();
            unawaited(ws.refreshWeather().then((_) => applySky()));
          }),
        if (ws.place != null) ...[
          gap,
          TextButton(
            onPressed: () {
              Navigator.pop(c);
              ws.setPlace(null);
              applySky();
            },
            child: const Text('Remove city'),
          ),
        ],
      ];
    });
  }

  /// Re-aims the sky and switches the whole app between day and night colors.
  void applySky() {
    if (!mounted) return;
    ws.aimSky();
    _lastSkyPhase = ws.resolveSkyPhase();
    final dark = ws.darkSky();
    if (dark != darkMode) {
      darkMode = dark;
      void mark(Element e) {
        e.markNeedsBuild();
        e.visitChildren(mark);
      }
      WidgetsBinding.instance.rootElement?.visitChildren(mark);
    }
    refresh();
  }

  void cycleSky() {
    const modes = ['auto', 'dawn', 'morning', 'afternoon', 'dusk', 'night'];
    ws.skyMode = modes[(modes.indexOf(ws.skyMode) + 1) % modes.length];
    applySky();
    tell(switch (ws.skyMode) {
      'auto' => 'The sky follows your local time.',
      'dawn' => 'Always sunrise.',
      'morning' => 'Always morning.',
      'afternoon' => 'Always afternoon.',
      'dusk' => 'Always evening.',
      _ => 'Always night.',
    });
  }

  Widget roundButton(IconData icon, String hint, VoidCallback onTap, {bool solid = false, double size = 44}) =>
      IconButton(
        tooltip: hint,
        onPressed: onTap,
        style: IconButton.styleFrom(
          backgroundColor: solid ? tone(0xFF1A1A1C, 0xFFF6F6F8) : glass,
          foregroundColor: solid ? tone(0xFFFFFFFF, 0xFF1A1A1C) : ink,
          fixedSize: Size.square(size),
          minimumSize: Size.square(size),
          padding: EdgeInsets.zero,
        ),
        icon: Icon(icon, size: 21),
      );
}
