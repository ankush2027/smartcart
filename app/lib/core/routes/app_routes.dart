import 'package:flutter/material.dart';

import '../../features/auth/controllers/auth_controller.dart';
import '../../features/auth/screens/auth_entry_screen.dart';
import '../../features/auth/models/auth_user.dart';
import '../../features/checkout/data/checkout_repository.dart';
import '../../features/customer/data/cart_repository.dart';
import '../../features/customer/screens/customer_screen.dart';
import '../../features/customer/services/cart_pairing_service.dart';
import '../../features/manager/data/manager_repository.dart';
import '../../features/manager/screens/manager_screen.dart';

abstract final class AppRoutes {
  static const authentication = '/';

  // A single guarded root prevents back navigation into a signed-out session.
  static Map<String, WidgetBuilder> routes(
    AuthController controller,
    CartRepository cartRepository,
    ManagerRepository managerRepository, {
    CartPairingService? pairing,
    CheckoutRepository? checkoutRepository,
  }) => {
    authentication: (_) => ListenableBuilder(
      listenable: controller,
      builder: (context, child) {
        final user = controller.user;
        return user == null
            ? AuthEntryScreen(controller: controller)
            : user.role == UserRole.customer
            ? CustomerScreen(
                key: ValueKey(user.uid),
                auth: controller,
                repository: cartRepository,
                pairing: pairing,
                checkoutRepository: checkoutRepository,
              )
            : ManagerScreen(
                key: ValueKey(user.uid),
                auth: controller,
                repository: managerRepository,
              );
      },
    ),
  };
}
