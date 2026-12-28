/// Small decisions shared by the host's theme, PDF callback and book switch paths.
int themePageCountForSlot(int? epubPageCount) {
  // A PDF slot has no EPUB page count: preserve its shared page field.
  final int count = epubPageCount ?? 0x7fffffff;
  return count < 1 ? 1 : count;
}

int pdfReportedSlot(int pane, int sourceCol) => pane * 2 + sourceCol;

Future<void> saveLeavingBookState(Future<void> Function() saveLeaving) async {
  // Persist before the slot owner changes to the incoming book.
  await saveLeaving();
}
