#ifndef CLARET_GETS_H
#define CLARET_GETS_H

typedef struct {
    const char *name, *title, *about, *url, *zip, *tree;
    unsigned long bytes;
} bc_get_t;

static const bc_get_t BC_GETS[] = {
    { "mark", "Mark Up the Screen", "Circle or point at something, then paste it", "", "", "", 0 },
    { "terminal", "Terminal", "Type a command and run it, here or in your terminal app", "", "", "", 0 },
    { "browser", "Browser", "Find open tabs, bookmarks and history", "", "", "", 0 },
};

#endif
