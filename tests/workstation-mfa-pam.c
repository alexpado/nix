#include <security/pam_appl.h>
#include <security/pam_ext.h>
#include <security/pam_modules.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

PAM_EXTERN int pam_sm_authenticate(pam_handle_t *pam, int flags, int argc, const char **argv)
{
    const char *password = NULL;
    FILE *trace = fopen("pam-trace", "a");
    (void)flags;
    if (argc != 1 || trace == NULL)
        return PAM_SYSTEM_ERR;

    fprintf(trace, "%s\n", argv[0]);
    fclose(trace);

    if (strcmp(argv[0], "password") == 0) {
        int status = pam_get_authtok(pam, PAM_AUTHTOK, &password, "Password: ");
        if (status != PAM_SUCCESS)
            return status;
        return strcmp(password, "fixture-password") == 0 ? PAM_SUCCESS : PAM_AUTH_ERR;
    }
    if (strcmp(argv[0], "keyring") == 0) {
        if (pam_get_authtok(pam, PAM_AUTHTOK, &password, NULL) != PAM_SUCCESS ||
            strcmp(password, "fixture-password") != 0)
            abort();
        return PAM_SUCCESS;
    }
    if (strcmp(argv[0], "fido") == 0) {
        const char *result = getenv("PAM_TEST_FIDO");
        if (result != NULL && strcmp(result, "valid") == 0)
            return PAM_SUCCESS;
        if (result != NULL && strcmp(result, "absent") == 0)
            return PAM_AUTHINFO_UNAVAIL;
        return PAM_AUTH_ERR;
    }
    return PAM_SYSTEM_ERR;
}
