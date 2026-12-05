/*
 * Generated ma_client_plugin.c for Bazel build of mariadb-connector-c 3.4.3
 */
#include <ma_global.h>
#include <ma_sys.h>
#include <ma_common.h>
#include <ma_string.h>
#include <mysql.h>
#include <mysql/client_plugin.h>
#include <errmsg.h>
#include <ma_pthread.h>

extern struct st_mysql_client_plugin pvio_socket_client_plugin;
extern struct st_mysql_client_plugin mysql_native_password_client_plugin;
extern struct st_mysql_client_plugin mysql_old_password_client_plugin;
extern struct st_mysql_client_plugin caching_sha2_password_client_plugin;

struct st_mysql_client_plugin *mysql_client_builtins[] = {
  (struct st_mysql_client_plugin *)&pvio_socket_client_plugin,
  (struct st_mysql_client_plugin *)&mysql_native_password_client_plugin,
  (struct st_mysql_client_plugin *)&mysql_old_password_client_plugin,
  (struct st_mysql_client_plugin *)&caching_sha2_password_client_plugin,
  0
};
const char *disabled_plugins = "";
