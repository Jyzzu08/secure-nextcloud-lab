#!/bin/bash
set -euo pipefail

if [ -f .env ]; then
  # shellcheck disable=SC1091
  source .env
else
  echo "[ERROR] .env file not found in project root."
  exit 1
fi

: "${LDAP_BASE_DN:?LDAP_BASE_DN is required}"
: "${LDAP_ADMIN_PASSWORD:?LDAP_ADMIN_PASSWORD is required}"

# Demo user defaults if they are not present in .env
LDAP_DEMO_ADMIN_UID="${LDAP_DEMO_ADMIN_UID:-admin1}"
LDAP_DEMO_ADMIN_CN="${LDAP_DEMO_ADMIN_CN:-Admin One}"
LDAP_DEMO_ADMIN_SN="${LDAP_DEMO_ADMIN_SN:-One}"
LDAP_DEMO_ADMIN_PASSWORD="${LDAP_DEMO_ADMIN_PASSWORD:-}"

LDAP_DEMO_TEACHER_UID="${LDAP_DEMO_TEACHER_UID:-teacher1}"
LDAP_DEMO_TEACHER_CN="${LDAP_DEMO_TEACHER_CN:-Teacher One}"
LDAP_DEMO_TEACHER_SN="${LDAP_DEMO_TEACHER_SN:-One}"
LDAP_DEMO_TEACHER_PASSWORD="${LDAP_DEMO_TEACHER_PASSWORD:-}"

LDAP_DEMO_STUDENT_UID="${LDAP_DEMO_STUDENT_UID:-student1}"
LDAP_DEMO_STUDENT_CN="${LDAP_DEMO_STUDENT_CN:-Student One}"
LDAP_DEMO_STUDENT_SN="${LDAP_DEMO_STUDENT_SN:-One}"
LDAP_DEMO_STUDENT_PASSWORD="${LDAP_DEMO_STUDENT_PASSWORD:-}"

if [ -z "$LDAP_DEMO_ADMIN_PASSWORD" ] || [ -z "$LDAP_DEMO_TEACHER_PASSWORD" ] || [ -z "$LDAP_DEMO_STUDENT_PASSWORD" ]; then
  echo "[ERROR] LDAP demo passwords are missing in .env."
  echo "        Required vars: LDAP_DEMO_ADMIN_PASSWORD, LDAP_DEMO_TEACHER_PASSWORD, LDAP_DEMO_STUDENT_PASSWORD"
  exit 1
fi

BIND_DN="cn=admin,${LDAP_BASE_DN}"

echo "=========================================="
echo " LDAP bootstrap: ${LDAP_BASE_DN}"
echo "=========================================="

echo "[INFO] Waiting 5 seconds for LDAP readiness..."
sleep 5

echo "[1/2] Creating organizational units and groups..."
docker exec -i sclab_openldap ldapadd -x -D "$BIND_DN" -w "$LDAP_ADMIN_PASSWORD" -c <<EOF
dn: ou=people,${LDAP_BASE_DN}
objectClass: organizationalUnit
ou: people

dn: ou=groups,${LDAP_BASE_DN}
objectClass: organizationalUnit
ou: groups

dn: cn=admins,ou=groups,${LDAP_BASE_DN}
objectClass: posixGroup
cn: admins
gidNumber: 5000

dn: cn=teachers,ou=groups,${LDAP_BASE_DN}
objectClass: posixGroup
cn: teachers
gidNumber: 5001

dn: cn=students,ou=groups,${LDAP_BASE_DN}
objectClass: posixGroup
cn: students
gidNumber: 5002
EOF

echo "[OK] Base LDAP structure processed."

echo "[2/2] Creating demo users..."
docker exec -i sclab_openldap ldapadd -x -D "$BIND_DN" -w "$LDAP_ADMIN_PASSWORD" -c <<EOF
dn: uid=${LDAP_DEMO_ADMIN_UID},ou=people,${LDAP_BASE_DN}
objectClass: inetOrgPerson
objectClass: posixAccount
objectClass: shadowAccount
cn: ${LDAP_DEMO_ADMIN_CN}
sn: ${LDAP_DEMO_ADMIN_SN}
uid: ${LDAP_DEMO_ADMIN_UID}
uidNumber: 1000
gidNumber: 5000
homeDirectory: /home/${LDAP_DEMO_ADMIN_UID}
loginShell: /bin/bash
userPassword: ${LDAP_DEMO_ADMIN_PASSWORD}

dn: uid=${LDAP_DEMO_TEACHER_UID},ou=people,${LDAP_BASE_DN}
objectClass: inetOrgPerson
objectClass: posixAccount
objectClass: shadowAccount
cn: ${LDAP_DEMO_TEACHER_CN}
sn: ${LDAP_DEMO_TEACHER_SN}
uid: ${LDAP_DEMO_TEACHER_UID}
uidNumber: 1001
gidNumber: 5001
homeDirectory: /home/${LDAP_DEMO_TEACHER_UID}
loginShell: /bin/bash
userPassword: ${LDAP_DEMO_TEACHER_PASSWORD}

dn: uid=${LDAP_DEMO_STUDENT_UID},ou=people,${LDAP_BASE_DN}
objectClass: inetOrgPerson
objectClass: posixAccount
objectClass: shadowAccount
cn: ${LDAP_DEMO_STUDENT_CN}
sn: ${LDAP_DEMO_STUDENT_SN}
uid: ${LDAP_DEMO_STUDENT_UID}
uidNumber: 1002
gidNumber: 5002
homeDirectory: /home/${LDAP_DEMO_STUDENT_UID}
loginShell: /bin/bash
userPassword: ${LDAP_DEMO_STUDENT_PASSWORD}
EOF

echo "=========================================="
echo "[OK] LDAP demo users processed."
echo "     If you see 'Already exists', it is expected on re-runs."
echo "=========================================="

