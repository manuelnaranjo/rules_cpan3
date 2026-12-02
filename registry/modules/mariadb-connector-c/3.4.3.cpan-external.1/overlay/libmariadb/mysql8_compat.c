#include <mysql.h>

unsigned long STDCALL mysql_real_escape_string_quote(
    MYSQL *mysql, char *to, const char *from, unsigned long length, char quote) {
  (void)quote;
  return mysql_real_escape_string(mysql, to, from, length);
}

my_bool STDCALL mysql_stmt_bind_named_param(
    MYSQL_STMT *stmt, MYSQL_BIND *bnd, unsigned n_params, const char **names) {
  (void)n_params;
  (void)names;
  return mysql_stmt_bind_param(stmt, bnd);
}
