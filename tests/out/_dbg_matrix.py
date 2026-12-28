# -*- coding: utf-8 -*-
import sys
sys.path.insert(0, r"G:\OCRPDF\tests\acceptance")
import coords

mb = [0.0, 0.0, 595.0, 842.0]
for rot in (0, 90, 180, 270):
    dw, dh = coords.display_size(mb, rot)
    M = coords.stamp_matrix(mb, rot)
    print("rot=%3d M=%s display=%sx%s" % (rot, M, dw, dh))
    for (x_pt, y_pt) in [(59.4, 118.44), (59.4, 132.84)]:
        x_bu, y_bu = x_pt, dh - y_pt
        a, b, c, d, e, f = M
        stamp = (a*x_bu + c*y_bu + e, b*x_bu + d*y_bu + f)
        direct = coords.display_pt_to_user(x_pt, y_pt, mb, rot)
        print("   pt=(%.2f,%.2f) y_bu=%.2f  stamp=%s  display_pt_to_user=%s  DIFF=%.4f" % (
            x_pt, y_pt, y_bu,
            tuple(round(v, 3) for v in stamp),
            tuple(round(v, 3) for v in direct),
            abs(stamp[0]-direct[0]) + abs(stamp[1]-direct[1])))
