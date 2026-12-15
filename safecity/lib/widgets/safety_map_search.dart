import 'dart:async';

import 'package:flutter/material.dart';
import 'geoapify_attribution.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../services/places_service.dart';

/// Bounded search list above the map. No transparent full-map overlay.
class SafetyMapSearch extends StatefulWidget {
  final void Function(LatLng, String) onSelected;
  const SafetyMapSearch({super.key, required this.onSelected});

  @override
  State<SafetyMapSearch> createState() => _SafetyMapSearchState();
}

class _SafetyMapSearchState extends State<SafetyMapSearch> {
  final _controller = TextEditingController();
  final _places = PlacesService();
  Timer? _debounce;
  int _token = 0;
  bool _busy = false;
  List<Map<String, dynamic>> _results = const [];
  String? _message;

  void _changed(String value) {
    _debounce?.cancel();
    final token = ++_token;
    final query = value.trim();
    setState(() {
      _results = const [];
      _message = null;
      _busy = query.length >= 2;
    });
    if (query.length < 2) return;
    _debounce = Timer(const Duration(milliseconds: 450), () async {
      try {
        final results = await _places
            .searchPlaces(query, throwOnUnavailable: true)
            .timeout(const Duration(seconds: 20));
        if (!mounted || token != _token) return;
        setState(() {
          _results = results.whereType<Map<String, dynamic>>().take(8).toList();
          _message = _results.isEmpty ? 'No matching places.' : null;
          _busy = false;
        });
      } catch (_) {
        if (!mounted || token != _token) return;
        setState(() {
          _message = 'Search unavailable. Try again.';
          _busy = false;
        });
      }
    });
  }

  Future<void> _select(Map<String, dynamic> item) async {
    _debounce?.cancel();
    final token = ++_token;
    final title = (item['description'] ?? 'Selected area').toString();
    FocusScope.of(context).unfocus();
    setState(() {
      _results = const [];
      _busy = true;
      _message = null;
      _controller.text = title;
    });
    try {
      dynamic lat = item['lat'];
      dynamic lng = item['lng'];
      if (lat is! num || lng is! num) {
        final id = item['place_id'];
        if (id == null) throw StateError('Missing place');
        final details = await _places
            .getPlaceDetails(id.toString())
            .timeout(const Duration(seconds: 20));
        final loc = details?['geometry']?['location'];
        lat = loc?['lat'];
        lng = loc?['lng'];
      }
      if (lat is! num ||
          lng is! num ||
          !lat.isFinite ||
          !lng.isFinite ||
          lat.abs() > 90 ||
          lng.abs() > 180) {
        throw StateError('Invalid coordinates');
      }
      if (!mounted || token != _token) return;
      setState(() => _busy = false);
      widget.onSelected(LatLng(lat.toDouble(), lng.toDouble()), title);
    } catch (_) {
      if (!mounted || token != _token) return;
      setState(() {
        _busy = false;
        _message = 'Could not locate that place. Try again.';
      });
    }
  }

  @override
  void dispose() {
    _token++;
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const GeoapifyAttribution(),
        TextField(
          controller: _controller,
          onChanged: _changed,
          textInputAction: TextInputAction.search,
          onSubmitted: _changed,
          decoration: InputDecoration(
            hintText: 'Search any city or area',
            prefixIcon: const Icon(Icons.search),
            suffixIcon: _busy
                ? const Padding(
                    padding: EdgeInsets.all(14),
                    child: SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                : IconButton(
                    tooltip: 'Clear search',
                    onPressed: () {
                      _controller.clear();
                      _changed('');
                    },
                    icon: const Icon(Icons.close),
                  ),
            filled: true,
            fillColor: colors.surfaceContainerHighest,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(16),
              borderSide: BorderSide.none,
            ),
            isDense: true,
          ),
        ),
        if (_message != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              _message!,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        if (_results.isNotEmpty)
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 150),
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: _results.length,
              itemBuilder: (_, i) => ListTile(
                dense: true,
                leading: const Icon(Icons.place_outlined),
                title: Text(
                  (_results[i]['description'] ?? 'Place').toString(),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: () => _select(_results[i]),
              ),
            ),
          ),
      ],
    );
  }
}
