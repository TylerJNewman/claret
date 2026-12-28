#ifndef CLARET_RECORD_PLAN_H
#define CLARET_RECORD_PLAN_H

#include <math.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdlib.h>

enum { RECORD_STILLS = 20, RECORD_TRAIL = 128 };

typedef struct {
    double x;
    double y;
    double w;
    double h;
} record_box_t;

typedef struct {
    double from;
    double to;
} record_span_t;

typedef struct {
    double at;
    bool mark;
} record_still_t;

typedef struct {
    double since;
    double last;
    double shown;
    bool on;
} record_glow_t;

static const double RECORD_LONG = 1568.0;
static const double RECORD_CLICK = 12.0;
static const double RECORD_LEAST = 48.0;
static const double RECORD_HOLD_SECS = 0.15;
static const double RECORD_TRAIL_SECS = 0.8;
static const double RECORD_NEAR_SECS = 0.4;

static double record_within(double v, double low, double high) {
    return fmax(low, fmin(v, high));
}

static record_box_t record_area(double x0, double y0, double x1, double y1, double w, double h) {
    if (hypot(x1 - x0, y1 - y0) < RECORD_CLICK) {
        return (record_box_t){0.0, 0.0, w, h};
    }
    x0 = record_within(x0, 0.0, w), x1 = record_within(x1, 0.0, w);
    y0 = record_within(y0, 0.0, h), y1 = record_within(y1, 0.0, h);
    double wide = fmax(RECORD_LEAST, round(fabs(x1 - x0))), high = fmax(RECORD_LEAST, round(fabs(y1 - y0)));
    return (record_box_t){floor(fmin(fmin(x0, x1), w - wide)), floor(fmin(fmin(y0, y1), h - high)), wide, high};
}

static size_t record_side(double side, double other) {
    return (size_t)(side * fmin(1.0, RECORD_LONG / fmax(side, other)) / 2.0) * 2;
}

static record_box_t record_pill(record_box_t area, record_box_t room, double w, double h) {
    double gap = 12.0, right = area.x + area.w, top = area.y + area.h;
    double x = record_within(area.x + (area.w - w) * 0.5, room.x + gap, room.x + room.w - w - gap);
    double y = record_within(area.y + (area.h - h) * 0.5, room.y + gap, room.y + room.h - h - gap);
    if (area.y - gap - h >= room.y) {
        y = area.y - gap - h;
    } else if (top + gap + h <= room.y + room.h) {
        y = top + gap;
    } else if (right + gap + w <= room.x + room.w) {
        x = right + gap;
    } else if (area.x - gap - w >= room.x) {
        x = area.x - gap - w;
    } else {
        y = room.y + gap;
    }
    return (record_box_t){floor(x), floor(y), w, h};
}

static bool record_glow(record_glow_t *g, bool shift_alone, double since_key, double now) {
    if (!shift_alone) {
        g->since = 0.0;
    } else if (g->since == 0.0) {
        g->since = now;
    }
    double held = now - g->since;
    g->on = shift_alone && held >= RECORD_HOLD_SECS && since_key > held;
    g->shown = record_within(g->shown + (now - g->last) * (g->on ? 8.0 : -5.0), 0.0, 1.0);
    g->last = now;
    return g->on;
}

static double record_width(double age) {
    return age >= RECORD_TRAIL_SECS ? 0.0 : 9.0 * pow(1.0 - age / RECORD_TRAIL_SECS, 0.7);
}

static size_t record_stills(const record_span_t *marks, size_t n, double length, record_still_t *out) {
    double end = fmax(0.0, length - 0.1);
    size_t kept = n < RECORD_STILLS ? n : RECORD_STILLS, total = kept;
    for (size_t i = 0; i < kept; i++) {
        record_span_t m = marks[i * n / kept];
        out[i] = (record_still_t){record_within((m.from + m.to) * 0.5, 0.0, end), true};
    }
    size_t fill = (size_t)fmin(RECORD_STILLS - kept, fmax(2.0, ceil(length / 2.0) + 1.0));
    for (size_t i = 0; i < fill; i++) {
        double at = fill == 1 ? end : end * (double)i / (double)(fill - 1);
        bool near = false;
        for (size_t k = 0; k < kept; k++) {
            near = near || fabs(out[k].at - at) < RECORD_NEAR_SECS;
        }
        if (!near) {
            out[total++] = (record_still_t){at, false};
        }
    }
    for (size_t i = 1; i < total; i++) {
        record_still_t s = out[i];
        size_t k = i;
        for (; k > 0 && out[k - 1].at > s.at; k--) {
            out[k] = out[k - 1];
        }
        out[k] = s;
    }
    return total;
}

static bool record_alike(const unsigned char *a, const unsigned char *b, size_t n) {
    size_t changed = 0;
    for (size_t i = 0; i < n; i++) {
        changed += abs(a[i] - b[i]) > 12;
    }
    return changed <= 2;
}

#endif
