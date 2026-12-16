"""Draws the app icon: a split-flap tile with a bin on it. Needs cairocffi."""
import cairocffi as cairo, math, sys
S = 1024
surface = cairo.ImageSurface(cairo.FORMAT_RGB24, S, S)
c = cairo.Context(surface)
def rr(x, y, w, h, r):
    c.new_sub_path()
    for cx, cy, a in ((x+w-r, y+r, -90), (x+w-r, y+h-r, 0), (x+r, y+h-r, 90), (x+r, y+r, 180)):
        c.arc(cx, cy, r, math.radians(a), math.radians(a+90))
    c.close_path()
c.set_source_rgb(1, .776, .118); c.paint()
rr(142, 112, 740, 800, 84); c.clip()
c.set_source_rgb(.063, .188, .416); c.rectangle(0, 0, S, 512); c.fill()
c.set_source_rgb(.027, .102, .267); c.rectangle(0, 512, S, 512); c.fill()
c.set_source_rgb(.965, .945, .871)
rr(442, 232, 140, 70, 26); c.set_line_width(40); c.stroke()
rr(292, 290, 440, 72, 30); c.fill()
c.move_to(334, 398); c.line_to(690, 398); c.line_to(660, 762); c.curve_to(657, 786, 640, 800, 616, 800)
c.line_to(408, 800); c.curve_to(384, 800, 367, 786, 364, 762); c.close_path(); c.fill()
c.set_source_rgb(.027, .102, .267); c.set_line_cap(cairo.LINE_CAP_ROUND); c.set_line_width(30)
for x0, x1 in ((436, 448), (512, 512), (588, 576)): c.move_to(x0, 470); c.line_to(x1, 728); c.stroke()
c.set_source_rgb(.008, .039, .122); c.rectangle(0, 503, S, 18); c.fill()
surface.write_to_png(sys.argv[1])
