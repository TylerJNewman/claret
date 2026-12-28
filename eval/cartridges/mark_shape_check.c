#include "../../blood/cartridges/mark/shape.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum { HANDS = 400 };
static const char *const KINDS[] = {"rough", "round", "arrow"};
static mark_point_t g_p[4096];
static size_t g_n;
static double g_turn, g_size, g_shake[4];

static double any(double a, double b) { return a + (b - a) * (rand() / (double)RAND_MAX); }

static void put(double x, double y) {
    double k = (double)g_n, r = g_size * 0.012;
    double wx = r * (sin(k * 0.21 + g_shake[0]) + 0.6 * sin(k * 0.47 + g_shake[1])), wy = r * (sin(k * 0.19 + g_shake[2]) + 0.6 * sin(k * 0.53 + g_shake[3]));
    x = x * g_size + wx + any(-0.5, 0.5);
    y = y * g_size + wy + any(-0.5, 0.5);
    g_p[g_n++] = (mark_point_t){700 + x * cos(g_turn) - y * sin(g_turn), 500 + x * sin(g_turn) + y * cos(g_turn)};
}
static void line(double x0, double y0, double x1, double y1) {
    int steps = (int)fmax(4, hypot(x1 - x0, y1 - y0) * g_size / 6);
    for (int i = 0; i <= steps; i++) {
        double t = (double)i / steps;
        put(x0 + (x1 - x0) * t, y0 + (y1 - y0) * t);
    }
}
static void ring(double rx, double ry, double from, double sweep, double drift) {
    for (int i = 0; i <= 70; i++) {
        double t = i / 70.0, a = from + sweep * t, grow = 1 + drift * t;
        put(rx * cos(a) * grow, ry * sin(a) * grow);
    }
}

static void draw(const char *what) {
    double s = any(0, 6.28), way = rand() % 2 ? 1 : -1;
    if (!strcmp(what, "circle")) ring(0.5, 0.5 * any(0.85, 1), s, way * any(5.9, 6.6), any(-0.12, 0.12));
    else if (!strcmp(what, "circle left open")) ring(0.5, 0.5, s, way * any(5.5, 5.8), 0);
    else if (!strcmp(what, "circle that overshoots")) ring(0.5, 0.45, s, way * any(6.8, 7.8), any(0.05, 0.2));
    else if (!strcmp(what, "circle drawn twice")) ring(0.5, 0.42, s, way * any(11.5, 13), any(-0.1, 0.1));
    else if (!strcmp(what, "flat oval round text")) { g_turn = any(-0.05, 0.05); ring(0.8, any(0.22, 0.3), s, way * any(6.0, 6.7), any(-0.05, 0.05)); }
    else if (!strcmp(what, "straight arrow")) line(0, 0, 1, 0);
    else if (!strcmp(what, "bowed line")) for (int i = 0; i <= 40; i++) put(i / 40.0, 0.07 * way * sin(M_PI * i / 40.0));
    else if (!strcmp(what, "arrow with its own head")) { double b = any(0.15, 0.3); line(0, 0, 1, 0); line(1, 0, 1 - b, b * 0.7); line(1 - b, b * 0.7, 1, 0); line(1, 0, 1 - b, -b * 0.7); }
    else if (!strcmp(what, "curved arrow")) { double h = way * any(0.2, 0.35); for (int i = 0; i <= 50; i++) put(i / 50.0, h * sin(M_PI * i / 50.0)); }
    else if (!strcmp(what, "zigzag")) for (int i = 0; i < 5; i++) line(i * 0.2, i % 2 ? 0.4 : 0, (i + 1) * 0.2, i % 2 ? 0 : 0.4);
    else if (!strcmp(what, "tick")) { line(0, 0, 0.3, -0.35); line(0.3, -0.35, 1, 0.5); }
    else if (!strcmp(what, "L")) { line(0, 0, 0, -0.7); line(0, -0.7, 0.7, -0.7); }
    else if (!strcmp(what, "S")) for (int i = 0; i <= 60; i++) put(0.3 * sin(i / 60.0 * 6.28), i / 60.0);
}

int main(void) {
    static const struct { const char *what; mark_kind_t want; } cases[] = {
        {"circle", MARK_ROUND}, {"circle left open", MARK_ROUND}, {"circle that overshoots", MARK_ROUND}, {"circle drawn twice", MARK_ROUND}, {"flat oval round text", MARK_ROUND},
        {"straight arrow", MARK_ARROW}, {"bowed line", MARK_ARROW}, {"arrow with its own head", MARK_ARROW}, {"curved arrow", MARK_ARROW},
        {"zigzag", MARK_ROUGH}, {"tick", MARK_ROUGH}, {"L", MARK_ROUGH}, {"S", MARK_ROUGH},
    };
    int failed = 0;
    srand(7);
    for (size_t c = 0; c < sizeof cases / sizeof *cases; c++) {
        int got[3] = {0}, straight = 0, near = 0;
        for (int i = 0; i < HANDS; i++) {
            g_n = 0;
            g_turn = any(-M_PI, M_PI);
            g_size = any(50, 700);
            for (int k = 0; k < 4; k++) g_shake[k] = any(0, 6.28);
            draw(cases[c].what);
            mark_shape_t s = mark_shape(g_p, g_n);
            got[s.kind]++;
            if (s.kind == MARK_ARROW) {
                straight += fabs((s.from.x + s.to.x) / 2 - s.bend.x) + fabs((s.from.y + s.to.y) / 2 - s.bend.y) < 1e-6;
                near += hypot(s.to.x - 700 - g_size * cos(g_turn), s.to.y - 500 - g_size * sin(g_turn)) < g_size * 0.06 + 2;
            } else if (s.kind == MARK_ROUND) {
                near += hypot(s.from.x - 700, s.from.y - 500) < g_size * 0.1 + 2;
            }
        }
        int ok = got[cases[c].want] >= HANDS * 97 / 100;
        failed += !ok;
        printf("%s: %-24s %s %3d of %d (rough %d, round %d, arrow %d; straight %d, in place %d)\n", ok ? "ok" : "FAILED", cases[c].what, KINDS[cases[c].want], got[cases[c].want], HANDS, got[0], got[1], got[2], straight, near);
    }
    return failed != 0;
}
