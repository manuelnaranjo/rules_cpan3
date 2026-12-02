/*
 * Generated mariadb_version.h for Bazel build of mariadb-connector-c 3.4.3
 */
#ifndef _mariadb_version_h_
#define _mariadb_version_h_

#ifdef _CUSTOMCONFIG_
#include <custom_conf.h>
#else
#define PROTOCOL_VERSION                10
#define MARIADB_CLIENT_VERSION_STR      "10.8.8"
#define MARIADB_BASE_VERSION            "mariadb-10.8"
#define MARIADB_VERSION_ID              100808
#define MARIADB_PORT                    3306
#define MARIADB_UNIX_ADDR               "/run/mysqld/mysqld.sock"

#define MYSQL_CONFIG_NAME               "my"
#define MYSQL_VERSION_ID                100808
#define MYSQL_SERVER_VERSION            "10.8.8-MariaDB"

#define MARIADB_PACKAGE_VERSION         "3.4.3"
#define MARIADB_PACKAGE_VERSION_ID      30403
#define MARIADB_SYSTEM_TYPE             "Linux"
#define MARIADB_MACHINE_TYPE            "x86_64"
#define MARIADB_PLUGINDIR               "/usr/lib/mariadb/plugin"

#define MARIADB_VERSION_MAJOR 3
#define MARIADB_VERSION_MINOR 4
#define MARIADB_VERSION_PATCH 3

#endif /* _CUSTOMCONFIG_ */
#endif /* _mariadb_version_h_ */
