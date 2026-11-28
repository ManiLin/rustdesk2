import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class IDTextEditingController extends TextEditingController {
  IDTextEditingController({String? text}) : super(text: text);

  String get id => trimID(value.text);

  set id(String newID) => text = formatID(newID);
}

class IDTextInputFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
      TextEditingValue oldValue, TextEditingValue newValue) {
    if (!newValue.composing.isCollapsed || newValue.text == oldValue.text) {
      return newValue;
    }
    final formatted = formatID(newValue.text);
    // Keep a deleted grouping space deleted so Backspace and Delete can
    // continue across the boundary on the next keystroke.
    if (formatted == newValue.text ||
        (formatted == oldValue.text && newValue.text.length < formatted.length)) {
      return newValue;
    }

    int formattedOffset(int offset) {
      if (offset <= 0) return offset;
      var remaining = trimID(newValue.text.substring(0, offset)).length;
      var index = 0;
      while (index < formatted.length && remaining > 0) {
        if (formatted[index++] != ' ') remaining--;
      }
      return index;
    }

    return newValue.copyWith(
      text: formatted,
      selection: newValue.selection.copyWith(
        baseOffset: formattedOffset(newValue.selection.baseOffset),
        extentOffset: formattedOffset(newValue.selection.extentOffset),
      ),
      composing: TextRange.empty,
    );
  }
}

String formatID(String id) {
  String id2 = id.replaceAll(' ', '');
  String suffix = '';
  if (id2.endsWith(r'\r') || id2.endsWith(r'/r')) {
    suffix = id2.substring(id2.length - 2, id2.length);
    id2 = id2.substring(0, id2.length - 2);
  }
  if (int.tryParse(id2) == null) return id;
  String newID = '';
  if (id2.length <= 3) {
    newID = id2;
  } else {
    var n = id2.length;
    var a = n % 3 != 0 ? n % 3 : 3;
    newID = id2.substring(0, a);
    for (var i = a; i < n; i += 3) {
      newID += " ${id2.substring(i, i + 3)}";
    }
  }
  return newID + suffix;
}

String trimID(String id) {
  return id.replaceAll(' ', '');
}
