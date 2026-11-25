import 'package:flutter/material.dart';
import 'package:pinocchio_flutter/src/binding/pinocchio_configuration.dart';
import 'package:pinocchio_flutter/src/services/widget_finder.dart';
import 'package:pinocchio_flutter/src/services/widget_matcher.dart';

/// Simulates text input into text fields.
class TextInputSimulator {
  const TextInputSimulator(this._widgetFinder);

  final WidgetFinder _widgetFinder;

  /// Enters text into a text field identified by the given matcher.
  Future<void> enterText(
    WidgetMatcher matcher,
    String text,
    PinocchioConfiguration configuration,
  ) async {
    final editableTextState = switch (matcher) {
      FocusedElementMatcher() => _findEditableTextStateFromFocusedElement(),
      _ => _findEditableTextStateFromMatcher(matcher, configuration),
    };

    _applyText(editableTextState, text);
  }

  EditableTextState _findEditableTextStateFromFocusedElement() {
    final focusNode = FocusManager.instance.primaryFocus;

    if (focusNode == null ||
        focusNode == FocusManager.instance.rootScope ||
        focusNode is FocusScopeNode) {
      throw Exception('No element is currently focused');
    }

    final context = focusNode.context;
    if (context == null) {
      throw Exception('No element is currently focused');
    }

    EditableTextState? editableTextState;
    context.visitAncestorElements((element) {
      if (element is StatefulElement && element.state is EditableTextState) {
        editableTextState = element.state as EditableTextState;
        return false;
      }
      return true;
    });

    if (editableTextState == null) {
      throw Exception('Focused element is not a text field');
    }

    return editableTextState!;
  }

  /// The first [EditableTextState] in the subtree rooted at [root], including
  /// [root] itself.
  static EditableTextState? _findEditableTextStateIn(Element root) {
    EditableTextState? found;
    void visit(Element element) {
      if (found != null) return;
      if (element is StatefulElement && element.state is EditableTextState) {
        found = element.state as EditableTextState;
        return;
      }
      element.visitChildren(visit);
    }

    visit(root);
    return found;
  }

  EditableTextState _findEditableTextStateFromMatcher(
    WidgetMatcher matcher,
    PinocchioConfiguration configuration,
  ) {
    final element = _widgetFinder.findHittableElement(matcher, configuration);

    if (element == null) {
      throw Exception('Element matching ${matcher.toJson()} not found');
    }

    final editableTextState = _findEditableTextStateIn(element);
    if (editableTextState != null) return editableTextState;

    throw Exception(
      'Could not find an EditableText widget within the subtree of matcher ${matcher.toJson()}',
    );
  }

  void _applyText(EditableTextState editableTextState, String text) {
    // Route changes through EditableTextState so TextField/TextFormField
    // callbacks (for example onChanged) run like real keyboard input.
    editableTextState.updateEditingValue(
      TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      ),
    );

    // Schedule a frame to ensure the UI updates.
    WidgetsBinding.instance.scheduleFrame();
  }
}
