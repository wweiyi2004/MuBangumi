import 'package:flutter/material.dart';

import '../../widgets/app_ui.dart';

void roomMessage(BuildContext context, Object text) =>
    showSnackMessage(context, text, clearPrevious: false);
