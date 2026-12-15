/* muse 55704: exec_command_ext must deny (10) before replacing the
   process in every non-trusted mode; trusted execs /bin/true -> exit 0. */
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include "sa_std.h"
#ifndef SA_STD_ERR_PERMISSION_DENIED
#define SA_STD_ERR_PERMISSION_DENIED 10
#endif
#define U(s) ((const uint8_t *)(s))
int main(void) {
    const SaProcessArgv args[] = {{U("/bin/true"), 9}};
    int rc = sa_std_process_exec_command_ext(args, 1, NULL, 0, 0, NULL, 0, 0,
                                             0, 0, 0, 0, 0, 0, 0, NULL, 0, 0,
                                             NULL, 0, 0);
    printf("exec_rc=%d\n", rc);
    return rc == SA_STD_ERR_PERMISSION_DENIED ? 0 : 1;
}
