import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/legacy/epub_engine/epub_css.dart';

void main() {
  test('bounded positioned-animation declarations survive CSS parsing without affecting ordinary text', () {
    final CssDecl d = CssSheet.parseInline(
      'position:relative; top:40px; left:-50px; animation-name:mymove; animation-duration:5s; color:#123456',
    );
    expect(d.position, 'relative');
    expect(d.insetTop, '40px');
    expect(d.insetLeft, '-50px');
    expect(d.insetRight, isNull);
    expect(d.animationName, 'mymove');
    expect(d.animationDurationSeconds, 5.0);
    expect(d.colorArgb, 0xFF123456);
    final CssDecl ms = CssSheet.parseInline(
      'animation-duration:250ms;position:absolute;bottom:10%',
    );
    expect(ms.animationDurationSeconds, 0.25);
    expect(ms.position, 'absolute');
    expect(ms.insetBottom, '10%');
    final CssDecl bad = CssSheet.parseInline(
      'position:sticky;top:calc(1px);animation-duration:5;animation-name:123',
    );
    expect(bad.position, isNull);
    expect(bad.insetTop, isNull);
    expect(bad.animationDurationSeconds, isNull);
    expect(bad.animationName, isNull);
    expect(CssSheet.parseInline('position:relative').isEmpty, isFalse);
    expect(CssDecl.empty.position, isNull);
  });

  test('rotation keyframes accept bounded from/to rotate degrees and reject unsupported timelines', () {
    final m = parseCssRotationKeyframes('''
      @keyframes mymove { from {transform:rotateZ(360deg);} to {transform:rotateZ(0deg);} }
      @keyframes percent { 0% { transform: rotate(-90deg); } 100% { transform: rotate(270deg); } }
    ''');
    expect(m['mymove']!.fromDegrees, 360);
    expect(m['mymove']!.toDegrees, 0);
    expect(m['percent']!.fromDegrees, -90);
    expect(m['percent']!.toDegrees, 270);
    final bad = parseCssRotationKeyframes('''
      @keyframes multi { from { transform: translateX(4px) rotate(10deg); } to { transform: rotate(20deg); } }
      @keyframes radians { from { transform: rotate(1rad); } to { transform: rotate(0deg); } }
      @keyframes missing { from { transform: rotate(10deg); } }
      @keyframes middle { from { transform: rotate(0deg); } 50% { transform: rotate(90deg); } to { transform: rotate(180deg); } }
      @keyframes broken { from { transform: rotate(10deg); }
    ''');
    expect(bad, isEmpty);
  });
}
