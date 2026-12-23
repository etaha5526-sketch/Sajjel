/// How a value of an exported column is written.
enum ExportValue { text, money, day, instant, code, yesNo }

/// The files of a center's copy, with the columns in the order the server
/// sends them (`export_center_data`). The name is also the file name.
enum ExportPart {
  students,
  guardians,
  subscriptions,
  payments,
  attendance,
  grades,
}

/// One page of a part; `next` is null on the last one.
typedef ExportPage = ({List<List<Object?>> rows, String? next});
