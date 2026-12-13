import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../models/trip_request.dart';
import '../../../core/theme/app_theme.dart';

/// Қабул қилинган фаол сафар картаси — "Якунлаш" тугмаси билан.
class ActiveRideCard extends StatelessWidget {
  const ActiveRideCard({
    super.key,
    required this.ride,
    required this.onComplete,
    this.onArrived,
  });

  final TripRequest ride;
  final VoidCallback onComplete;

  /// «Етиб келдим» — йўловчининг бош саҳифасидаги карточка «Йўлда» дан
  /// «Етиб келди» га ўтади. `null` бўлса тугма кўрсатилмайди.
  final VoidCallback? onArrived;

  static const _green = AppColors.primaryDark;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AvaLight.okSoft,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _green.withValues(alpha: 0.4), width: 1.5),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.directions_car,
              color: AppColors.primaryText, size: 20),
          const SizedBox(width: 8),
          Text(context.tr('active_ride'),
              style: const TextStyle(
                  fontSize: AppText.bodyLarge,
                  fontWeight: FontWeight.bold,
                  color: AppColors.primaryText)),
        ]),
        const SizedBox(height: 10),
        Text('📞 ${ride.userPhone}',
            style: const TextStyle(
                fontSize: AppText.bodyMedium,
                fontWeight: FontWeight.w600)),
        Text('📍 ${ride.from} → ${ride.to}',
            style: TextStyle(
                fontSize: AppText.bodySmall, color: Colors.grey.shade700)),
        const SizedBox(height: 10),
        if (onArrived != null && !ride.hasArrived)
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: onArrived,
              icon: const Icon(Icons.where_to_vote_outlined, size: 18),
              label: Text(context.tr('drv_arrived_btn')),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.primaryText,
                side: const BorderSide(color: AppColors.primaryText),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),
          )
        else if (ride.hasArrived)
          Row(
            children: [
              const Icon(Icons.where_to_vote,
                  color: AppColors.primaryText, size: 16),
              const SizedBox(width: 6),
              Text(
                context.tr('driver_arrived_notified'),
                style: const TextStyle(
                  fontSize: AppText.bodySmall,
                  fontWeight: FontWeight.w600,
                  color: AppColors.primaryText,
                ),
              ),
            ],
          ),
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          child: ElevatedButton.icon(
            onPressed: onComplete,
            icon: const Icon(Icons.check_circle, size: 18),
            label: Text(context.tr('complete_ride')),
            style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.buttonFill,
                foregroundColor: AppColors.onPrimary,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10))),
          ),
        ),
      ]),
    );
  }
}
