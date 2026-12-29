#ifndef CLARET_GETS_H
#define CLARET_GETS_H

typedef struct {
    const char *name, *title, *about, *url, *zip, *tree;
    unsigned long bytes;
} bc_get_t;

static const bc_get_t BC_GETS[] = {
    { "mark", "Mark Up the Screen", "Circle or point at something, then paste it", "", "", "", 0 },
};

#endif
