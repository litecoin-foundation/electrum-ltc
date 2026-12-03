/* Start Electrum using the bundled Python runtime. */
#define PY_SSIZE_T_CLEAN
#include <Python.h>

#include <errno.h>
#include <limits.h>
#include <mach-o/dyld.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define PYTHON_HOME "/Frameworks/Python.framework/Versions/3.12"

static int bundle_path(char *out, size_t size, const char *contents, const char *suffix)
{
    int length = snprintf(out, size, "%s%s", contents, suffix);
    if (length < 0 || (size_t)length >= size) {
        fprintf(stderr, "Electrum-LTC: bundled runtime path is too long\n");
        return -1;
    }
    return 0;
}

int main(int argc, char **argv)
{
    char raw_executable[PATH_MAX];
    char executable[PATH_MAX];
    char contents[PATH_MAX];
    char home[PATH_MAX];
    char script[PATH_MAX];
    char certificates[PATH_MAX];
    uint32_t executable_size = sizeof(raw_executable);

    if (_NSGetExecutablePath(raw_executable, &executable_size) != 0) {
        fprintf(stderr, "Electrum-LTC: executable path is too long\n");
        return 1;
    }
    if (realpath(raw_executable, executable) == NULL) {
        fprintf(stderr, "Electrum-LTC: cannot resolve executable: %s\n", strerror(errno));
        return 1;
    }
    memcpy(contents, executable, strlen(executable) + 1);
    char *separator = strrchr(contents, '/');
    if (separator == NULL) {
        fprintf(stderr, "Electrum-LTC: cannot locate application bundle\n");
        return 1;
    }
    *separator = '\0';
    separator = strrchr(contents, '/');
    if (separator == NULL || strcmp(separator, "/MacOS") != 0) {
        fprintf(stderr, "Electrum-LTC: executable must be inside Contents/MacOS\n");
        return 1;
    }
    *separator = '\0';
    separator = strrchr(contents, '/');
    if (separator == NULL || strcmp(separator, "/Contents") != 0) {
        fprintf(stderr, "Electrum-LTC: executable must be inside an application bundle\n");
        return 1;
    }
    if (bundle_path(home, sizeof(home), contents, PYTHON_HOME) != 0 ||
        bundle_path(script, sizeof(script), contents, "/Resources/app/run_electrum") != 0 ||
        bundle_path(certificates, sizeof(certificates), contents,
                    PYTHON_HOME "/lib/python3.12/site-packages/certifi/cacert.pem") != 0) {
        return 1;
    }
    if (setenv("SSL_CERT_FILE", certificates, 1) != 0) {
        fprintf(stderr, "Electrum-LTC: cannot configure bundled certificates: %s\n", strerror(errno));
        return 1;
    }

    PyConfig config;
    PyConfig_InitIsolatedConfig(&config);
    PyPreConfig preconfig;
    PyPreConfig_InitIsolatedConfig(&preconfig);
    preconfig.utf8_mode = 1;
    PyStatus status = Py_PreInitialize(&preconfig);
    if (PyStatus_Exception(status)) {
        goto python_error;
    }
    /* multiprocessing passes Python flags before -c.
       Leave Electrum's -m/-s/-P options to its own parser. */
    int argument = 1;
    while (argument < argc &&
           (strcmp(argv[argument], "-I") == 0 || strcmp(argv[argument], "-E") == 0 ||
            strcmp(argv[argument], "-s") == 0 || strcmp(argv[argument], "-S") == 0 ||
            strcmp(argv[argument], "-B") == 0 || strcmp(argv[argument], "-P") == 0)) {
        ++argument;
    }
    int python_command = argument + 1 < argc && strcmp(argv[argument], "-c") == 0;
    config.parse_argv = python_command;
    config.site_import = 0;
    config.write_bytecode = 0;
    config.install_signal_handlers = 1;
    config.module_search_paths_set = 1;

    status = PyConfig_SetBytesArgv(&config, argc, argv);
    if (PyStatus_Exception(status)) {
        goto python_error;
    }
    status = PyConfig_SetBytesString(&config, &config.program_name, executable);
    if (PyStatus_Exception(status)) {
        goto python_error;
    }
    status = PyConfig_SetBytesString(&config, &config.executable, executable);
    if (PyStatus_Exception(status)) {
        goto python_error;
    }
    status = PyConfig_SetBytesString(&config, &config.home, home);
    if (PyStatus_Exception(status)) {
        goto python_error;
    }
    if (!python_command) {
        status = PyConfig_SetBytesString(&config, &config.run_filename, script);
        if (PyStatus_Exception(status)) {
            goto python_error;
        }
    }

    const char *module_paths[] = {
        "/Resources/app",
        PYTHON_HOME "/lib/python3.12",
        PYTHON_HOME "/lib/python3.12/lib-dynload",
        PYTHON_HOME "/lib/python3.12/site-packages",
    };
    for (size_t i = 0; i < sizeof(module_paths) / sizeof(module_paths[0]); ++i) {
        char path[PATH_MAX];
        if (bundle_path(path, sizeof(path), contents, module_paths[i]) != 0) {
            PyConfig_Clear(&config);
            return 1;
        }
        wchar_t *wide_path = Py_DecodeLocale(path, NULL);
        if (wide_path == NULL) {
            status = PyStatus_Error("cannot decode bundled Python module path");
            goto python_error;
        }
        status = PyWideStringList_Append(&config.module_search_paths, wide_path);
        PyMem_RawFree(wide_path);
        if (PyStatus_Exception(status)) {
            goto python_error;
        }
    }

    status = Py_InitializeFromConfig(&config);
    if (PyStatus_Exception(status)) {
        goto python_error;
    }
    PyConfig_Clear(&config);
    return Py_RunMain();

python_error:
    if (PyStatus_IsExit(status)) {
        int exitcode = status.exitcode;
        PyConfig_Clear(&config);
        return exitcode;
    }
    fprintf(stderr, "Electrum-LTC: Python initialization failed: %s\n",
            status.err_msg != NULL ? status.err_msg : "unknown error");
    PyConfig_Clear(&config);
    return 1;
}
