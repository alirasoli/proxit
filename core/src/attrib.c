#include <libproc.h>
#include <sys/proc_info.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static int port_matches(const struct socket_info *info, int port, int proto, int listening) {
    (void)listening;
    if (info->soi_protocol != proto) return 0;
    int local_port = (int)ntohs((unsigned short)info->soi_proto.pri_in.insi_lport);
    return local_port == port;
}

int proxit_pid_for_port(int port, int proto, int listening, char *path, int pathlen, int *uid) {
    int cap = proc_listallpids(NULL, 0);
    if (cap <= 0) return -1;
    cap += 64;
    pid_t *pids = calloc((size_t)cap, sizeof(pid_t));
    if (!pids) return -1;
    int n = proc_listallpids(pids, cap * (int)sizeof(pid_t));
    if (n <= 0) { free(pids); return -1; }
    int count = n / (int)sizeof(pid_t);

    for (int i = 0; i < count; i++) {
        pid_t pid = pids[i];
        if (pid <= 0) continue;
        int size = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, NULL, 0);
        if (size <= 0) continue;
        int maxfds = size / (int)PROC_PIDLISTFD_SIZE + 8;
        struct proc_fdinfo *fds = calloc((size_t)maxfds, sizeof(struct proc_fdinfo));
        if (!fds) continue;
        int got = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, fds, maxfds * (int)sizeof(struct proc_fdinfo));
        int fdcount = got > 0 ? got / (int)sizeof(struct proc_fdinfo) : 0;
        for (int j = 0; j < fdcount; j++) {
            if (fds[j].proc_fdtype != PROX_FDTYPE_SOCKET) continue;
            struct socket_fdinfo si;
            memset(&si, 0, sizeof(si));
            int rc = proc_pidfdinfo(pid, fds[j].proc_fd, PROC_PIDFDSOCKETINFO, &si, sizeof(si));
            if (rc != (int)sizeof(si)) continue;
            if (!port_matches(&si.psi, port, proto, listening)) continue;
            if (path && pathlen > 0) {
                int plen = proc_pidpath(pid, path, (uint32_t)pathlen);
                if (plen <= 0) path[0] = '\0';
            }
            if (uid) {
                struct proc_bsdinfo bsd;
                memset(&bsd, 0, sizeof(bsd));
                if (proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, sizeof(bsd)) == (int)sizeof(bsd)) {
                    *uid = (int)bsd.pbi_uid;
                } else {
                    *uid = -1;
                }
            }
            free(fds);
            free(pids);
            return (int)pid;
        }
        free(fds);
    }
    free(pids);
    return -1;
}
