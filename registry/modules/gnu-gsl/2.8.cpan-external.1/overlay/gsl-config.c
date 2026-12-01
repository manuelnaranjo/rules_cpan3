#include <stdio.h>
#include <string.h>

int main(int argc, char **argv) {
    for (int i = 1; i < argc; i++) {
        if (strcmp(argv[i], "--version") == 0) {
            printf("2.8\n");
        } else if (strcmp(argv[i], "--libs") == 0 || strcmp(argv[i], "--libs-without-cblas") == 0) {
            printf("-lgsl -lm\n");
        } else if (strcmp(argv[i], "--cflags") == 0) {
            printf("\n");
        } else if (strcmp(argv[i], "--prefix") == 0) {
            printf("/usr\n");
        }
    }
    return 0;
}
