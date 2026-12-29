#ifndef CLARET_MARK_SHAPE_H
#define CLARET_MARK_SHAPE_H

#include <math.h>
#include <stddef.h>

enum { MARK_POINTS = 64 };

typedef struct {
    double x;
    double y;
} mark_point_t;

typedef enum { MARK_ROUGH, MARK_ROUND, MARK_ARROW } mark_kind_t;

typedef struct {
    mark_kind_t kind;
    mark_point_t from;
    mark_point_t bend;
    mark_point_t to;
} mark_shape_t;

static const double MARK_CLOSED_GAP = 0.4;
static const double MARK_ROUND_FILL = 0.32;
static const double MARK_ROUND_FLATTEST = 0.2;
static const double MARK_CIRCLE_RATIO = 0.8;
static const double MARK_STRAIGHT = 0.12;
static const double MARK_LEVEL_SLOPE = 0.0875;
static const double MARK_HEAD_ZONE = 0.5;
static const double MARK_CURVE_MISS = 0.07;

static double mark_span(mark_point_t a, mark_point_t b) {
    return hypot(b.x - a.x, b.y - a.y);
}

static double mark_length(const mark_point_t *p, size_t n) {
    double total = 0.0;
    for (size_t i = 1; i < n; i++) {
        total += mark_span(p[i - 1], p[i]);
    }
    return total;
}

static void mark_even(const mark_point_t *p, size_t n, mark_point_t *out) {
    double step = mark_length(p, n) / (MARK_POINTS - 1), walked = 0.0;
    size_t at = 1;
    out[0] = p[0];
    for (int k = 1; k < MARK_POINTS - 1; k++) {
        while (at + 1 < n && walked + mark_span(p[at - 1], p[at]) < step * k) {
            walked += mark_span(p[at - 1], p[at]);
            at++;
        }
        double span = mark_span(p[at - 1], p[at]);
        double t = span > 0.0 ? fmin(1.0, (step * k - walked) / span) : 0.0;
        out[k] = (mark_point_t){p[at - 1].x + (p[at].x - p[at - 1].x) * t, p[at - 1].y + (p[at].y - p[at - 1].y) * t};
    }
    out[MARK_POINTS - 1] = p[n - 1];
}

static int mark_round(const mark_point_t *p, mark_shape_t *shape) {
    int first = 0, last = MARK_POINTS - 1;
    double gap = mark_span(p[first], p[last]), best = gap * 0.5;
    for (int i = 0; i < MARK_POINTS; i++) {
        for (int j = i + MARK_POINTS * 9 / 20; j < MARK_POINTS; j++) {
            if (mark_span(p[i], p[j]) < best) {
                best = gap = mark_span(p[i], p[j]);
                first = i;
                last = j;
            }
        }
    }
    double x0 = p[first].x, x1 = x0, y0 = p[first].y, y1 = y0, area = 0.0;
    for (int i = first; i <= last; i++) {
        mark_point_t next = p[i < last ? i + 1 : first];
        x0 = fmin(x0, p[i].x);
        x1 = fmax(x1, p[i].x);
        y0 = fmin(y0, p[i].y);
        y1 = fmax(y1, p[i].y);
        area += (p[i].x * next.y - next.x * p[i].y) * 0.5;
    }
    double w = x1 - x0, h = y1 - y0, big = fmax(w, h), small = fmin(w, h), length = mark_length(p + first, (size_t)(last - first + 1));
    if (gap > MARK_CLOSED_GAP * big || length < 2.0 * big || length > 5.5 * (w + h) || small < fmax(10.0, MARK_ROUND_FLATTEST * big) || fabs(area) < MARK_ROUND_FILL * w * h) {
        return 0;
    }
    if (small > MARK_CIRCLE_RATIO * big) {
        w = h = (w + h) * 0.5;
    }
    *shape = (mark_shape_t){MARK_ROUND, {(x0 + x1) * 0.5, (y0 + y1) * 0.5}, {0.0, 0.0}, {w * 0.5, h * 0.5}};
    return 1;
}

static int mark_arrow(const mark_point_t *p, mark_shape_t *shape) {
    mark_point_t from = p[0];
    double far = 0.0;
    for (int i = 1; i < MARK_POINTS; i++) {
        far = fmax(far, mark_span(from, p[i]));
    }
    int tip = 0;
    while (mark_span(from, p[tip]) < far * 0.95 || (tip + 1 < MARK_POINTS && mark_span(from, p[tip + 1]) > mark_span(from, p[tip]))) {
        tip++;
    }
    mark_point_t to = p[tip];
    double shaft = mark_span(from, to), off = 0.0, weight = 0.0;
    mark_point_t bend = {0.0, 0.0};
    if (shaft <= 0.0 || mark_length(p, (size_t)tip + 1) > 2.0 * shaft) {
        return 0;
    }
    for (int i = tip; i < MARK_POINTS; i++) {
        if (mark_span(p[i], to) > MARK_HEAD_ZONE * shaft) {
            return 0;
        }
    }
    for (int i = 1; i < tip; i++) {
        double t = (double)i / tip, u = 1.0 - t, w = 2.0 * t * u;
        off = fmax(off, fabs((to.x - from.x) * (p[i].y - from.y) - (to.y - from.y) * (p[i].x - from.x)) / shaft);
        bend.x += w * (p[i].x - u * u * from.x - t * t * to.x);
        bend.y += w * (p[i].y - u * u * from.y - t * t * to.y);
        weight += w * w;
    }
    if (off <= MARK_STRAIGHT * shaft) {
        if (fabs(to.y - from.y) < MARK_LEVEL_SLOPE * fabs(to.x - from.x)) {
            from.y = to.y;
        } else if (fabs(to.x - from.x) < MARK_LEVEL_SLOPE * fabs(to.y - from.y)) {
            from.x = to.x;
        }
        *shape = (mark_shape_t){MARK_ARROW, from, {(from.x + to.x) * 0.5, (from.y + to.y) * 0.5}, to};
        return 1;
    }
    bend = (mark_point_t){bend.x / weight, bend.y / weight};
    for (int i = 1; i < tip; i++) {
        double t = (double)i / tip, u = 1.0 - t;
        mark_point_t on = {u * u * from.x + 2.0 * t * u * bend.x + t * t * to.x, u * u * from.y + 2.0 * t * u * bend.y + t * t * to.y};
        if (mark_span(on, p[i]) > MARK_CURVE_MISS * shaft) {
            return 0;
        }
    }
    *shape = (mark_shape_t){MARK_ARROW, from, bend, to};
    return 1;
}

static mark_shape_t mark_shape(const mark_point_t *p, size_t n) {
    mark_shape_t shape = {MARK_ROUGH, {0.0, 0.0}, {0.0, 0.0}, {0.0, 0.0}};
    mark_point_t even[MARK_POINTS];
    if (n > 1) {
        mark_even(p, n, even);
        (void)(mark_round(even, &shape) || mark_arrow(even, &shape));
    }
    return shape;
}

static int mark_is_head(const mark_point_t *p, size_t n, mark_shape_t last) {
    double shaft = mark_span(last.from, last.to);
    int near = 0;
    for (size_t i = 0; i < n; i++) {
        near = near || mark_span(p[i], last.to) < 24.0;
        if (mark_span(p[i], last.to) > fmin(60.0, shaft * MARK_HEAD_ZONE)) {
            return 0;
        }
    }
    return last.kind == MARK_ARROW && near;
}

#endif
