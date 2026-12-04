#!/bin/bash
if ( [ -z "$PG_PASS" ] || [ -z "$PG_HOST" ] || [ -z "$PG_PORT" ] )
then
  echo "$0: you need to set PG_PASS, PG_HOST and PG_PORT to run this script"
  exit 1
fi

export GHA2DB_PROJECTS_YAML="devstats-helm/projects.yaml"
export LIST_FN_PREFIX="devstats-helm/all_"
export GHA2DB_GHAPIFORCELICENSES=1
export GHA2DB_GHAPIFORCELANGS=1
export GHA2DB_GHAPISKIPEVENTS=1
export GHA2DB_GHAPISKIPCOMMITS=1
export GHA2DB_GITHUB_DEBUG=1

. ./devel/all_projs.sh || exit 2
# ghapi2db ends with status 3 when it finished all its passes but some GitHub API calls still failed after all
# its retries (its last line names them): go on with everything that is left and report it at the end
incomplete=''
for proj in $all
do
  db=$proj
  if [ "$proj" = "kubernetes" ]
  then
    db="gha"
  elif [ "$proj" = "all" ]
  then
    db="allprj"
  fi
  echo "Project: $proj, PDB: $db"
  GHA2DB_PROJECT=$proj PG_DB=$db ghapi2db
  rc=$?
  if [ "$rc" = "3" ]
  then
    incomplete="$incomplete $proj"
  elif [ ! "$rc" = "0" ]
  then
    exit 3
  fi
done
if [ -n "$incomplete" ]
then
  echo "$0: GitHub API calls failed after all retries, the data may be incomplete for:$incomplete"
  exit 3
fi
echo 'OK'
