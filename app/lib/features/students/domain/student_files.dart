import 'package:centers_app/features/students/domain/student_import.dart';
import 'package:centers_app/features/students/domain/student_models.dart';

/// Fixed texts of a card, translated by the caller.
typedef CardTexts = ({
  String center,
  String centerCode,
  String centerCodeLabel,
  String numberLabel,
  String activationLabel,
});

/// Files and printing on the phone.
abstract interface class StudentFiles {
  /// The phone's print screen (it can also save a PDF). [share] sends the
  /// file to another app instead, one card per page.
  Future<void> cards(
    List<StudentCard> cards,
    CardTexts texts, {
    bool share = false,
  });

  /// Null when the user picked nothing. Throws a [FormatException] for a file
  /// that cannot be read, or a [NoNameColumnException].
  Future<List<ImportRow>?> pickStudents();
}
