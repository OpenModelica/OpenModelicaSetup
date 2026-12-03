#!/bin/sh -x
# script to build the OpenModelica Windows installer: the nightly build, a pull request build,
# a maintenance build or a release, depending on what is given as the fourth argument:
#  master             the nightly build
#  #NUMBER            the head of that pull request
#  maintenance/vX.Y   the head of that maintenance branch
#  vX.Y.Z[-suffix]    that release tag
# see "where the installer goes" below for where each of them is uploaded
#
# everything is built below OM_BUILD_ROOT, c:\dev when not set: OpenModelica in OM64bit (e/OM64bit
# for the encryption build), the installers in OpenModelica_releases. The Jenkins pipeline gives
# each release series its own root, C:\OM128 for 1.28, and its own OMDev on that maintenance branch.
# Adrian Pop [adrian.pop@liu.se]
# 2013-10-03
#
# expects to have these things installed:
#  nsis installer
#  TortoiseSVN command line tools
#  jdk
#  git command line clients (PUT IT LAST IN THE PATH!) http://git-scm.com/downloads
#  OMDev in c:\OMDev
#

# get the ssh password via command line
export SSHUSER=$1
export MAKETHREADS=$2
export PLATFORM=$3 # 32bit or 64bit
export GIT_TAG=$4
# a pull request is given as "#NUMBER" or as the name of its local branch, PR_NUMBER_experimental;
# its head is fetched into that branch below
PR_NUMBER=""
if [[ "${GIT_TAG}" =~ ^#([0-9]+)$ ]] || [[ "${GIT_TAG}" =~ ^PR_([0-9]+)_experimental$ ]]; then
 PR_NUMBER="${BASH_REMATCH[1]}"
 export GIT_TAG="PR_${PR_NUMBER}_experimental"
fi
export OPENMODELICA_BRANCH=$GIT_TAG

# to build with encryption set OM_ENABLE_ENCRYPTION=yes
if [ "${OM_ENABLE_ENCRYPTION}" = "yes" ]; then
 export OM_ENCRYPT="e/"
 export OM_ENCRYPT_SUFFIX="-encryption"
 export OM_ENCRYPT_FLAGS="OM_ENABLE_ENCRYPTION=yes"
fi

# set the path to our tools
export PATH=$PATH:/c/Program\ Files/TortoiseSVN/bin/:/c/bin/jdk/bin:/c/bin/nsis/:/c/bin/git/bin:/c/Program\ Files/Git/bin:/c/Program\ Files/Microsoft/jdk-21.0.1.12-hotspot/

# the root of the build, as c:/dev for Windows and as /c/dev for msys
OM_ROOT_WIN=`cygpath -m "${OM_BUILD_ROOT:-c:/dev}"`
OM_ROOT=`cygpath -u "${OM_ROOT_WIN}"`
if [ ! -d "${OM_ROOT}/${OM_ENCRYPT}OM${PLATFORM}" ]; then
 echo "ERROR: there is no OpenModelica checkout in ${OM_ROOT}/${OM_ENCRYPT}OM${PLATFORM}"
 exit 1
fi

# is this a PR build?
PR_BUILD=""
PR_NAME=""

XPREFIX="x64"
if [ "${PLATFORM}" = "32bit" ]; then
	XPREFIX="x86"
fi

MSYSRUNTIME=""
if [ "${MSYSTEM}" = "UCRT64" ]; then
	MSYSRUNTIME="ucrt"
fi
if [ "${MSYSTEM}" = "MINGW64" ]; then
	MSYSRUNTIME="mingw"
fi
if [ "${MSYSTEM}" = "MINGW32" ]; then
	MSYSRUNTIME="mingw"
fi


# signing is optional so anyone can build the release; the Jenkins release jobs set
# OM_REQUIRE_SIGNING=yes so that they fail instead of shipping an unsigned installer
signing_failed() {
 if [ "${OM_REQUIRE_SIGNING}" = "yes" ]; then
  echo "ERROR: $1 and OM_REQUIRE_SIGNING=yes, stopping"
  exit 1
 fi
 echo "WARNING: $1, the installer will not be signed"
 SIGN_ENABLED=""
}

SIGN_ENABLED="yes"
SIGNTOOL=`find /c/Program\ Files\ \(x86\)/Windows\ Kits/10/ -wholename "*${XPREFIX}/signtool.exe" | tail -1`
if [ "${SIGNTOOL}" = "" ]; then
 signing_failed "could not find signtool.exe"
fi

# what signtool needs to use the eToken with a password: the signing certificate exported to
# a file, its key container as the eToken CSP names it, and that CSP. The container name can
# not be read from the token without the password and the certificate is not in any
# certificate store when no one is logged in, so the values that work on the release build
# machine are the defaults; set them in the environment when the certificate is renewed.
export TOKEN_CERT="${TOKEN_CERT:-C:\\dev\\sign\\osmc.cer}"
export TOKEN_CONTAINER="${TOKEN_CONTAINER:-p11#1c15877afe5ca77f}"
export TOKEN_CSP="${TOKEN_CSP:-eToken Base Cryptographic Provider}"
if [ -n "${SIGN_ENABLED}" ] && [ -n "${TOKEN_PW:+set}" ] && [ ! -f "$(cygpath -u "${TOKEN_CERT}")" ]; then
 signing_failed "the signing certificate ${TOKEN_CERT} does not exist"
fi

# sign a file with the eToken
# with TOKEN_PW set (Jenkins credential) the token is unlocked by the password alone, so this
# works from a service/session-0 agent without a SafeNet login; TOKEN_CERT, TOKEN_CONTAINER
# and TOKEN_CSP are set above.
# without TOKEN_PW it relies on an interactive SafeNet single sign-on, as before.
sign_file() {
 # keep the password out of the -x trace
 local xtrace=""
 case $- in *x*) xtrace="yes";; esac
 { set +x; } 2>/dev/null
 local status=0
 if [ -n "${TOKEN_PW}" ]; then
  echo "signing $1 with the token password, certificate ${TOKEN_CERT}, container ${TOKEN_CONTAINER}"
  "${SIGNTOOL}" sign //f "${TOKEN_CERT}" //csp "${TOKEN_CSP}" //kc "[{{${TOKEN_PW}}}]=${TOKEN_CONTAINER}" //tr "http://timestamp.globalsign.com/tsa/r6advanced1" //fd SHA256 //td SHA256 //v "$1" || status=$?
 else
  echo "signing $1 via the SafeNet single sign-on"
  "${SIGNTOOL}" sign //n "Open Source Modelica Consortium" //tr "http://timestamp.globalsign.com/tsa/r6advanced1" //a //fd SHA256 //td SHA256 //v "$1" || status=$?
 fi
 [ -n "${xtrace}" ] && set -x
 return ${status}
}

if [ -n "${SIGN_ENABLED}" ]; then
 echo "Testing if we can sign the executable with signtool.exe"
 if ! sign_file /c/dev/sign/OpenModelica.exe; then
  signing_failed "signing /c/dev/sign/OpenModelica.exe failed"
 fi
fi

# don't exit on error
set +e
# make sure we use the windows temp directory and not the msys/tmp one!

# !!!!! make sure we don't do rm -f /*
if [ ! -z "${TMP}" ]; then
 rm -rf ${TMP}/*
fi
if [ ! -z "${TEMP}" ]; then
 rm -rf ${TEMP}/*
fi
# of course msys2 changed the way one accesses the windows %TMP% and %TEMP% in sh
if [ ! -z "${ORIGINAL_TMP}" ]; then
export TMP=$ORIGINAL_TMP
fi
if [ ! -z "${ORIGINAL_TEMP}" ]; then
export TEMP=$ORIGINAL_TEMP
fi
if [ ! -z "${TMP}" ]; then
 rm -rf ${TMP}/*
fi
if [ ! -z "${TEMP}" ]; then
 rm -rf ${TEMP}/*
fi

# set the OPENMODELICAHOME and OPENMODELICALIBRARY
export OPENMODELICAHOME="${OM_ROOT_WIN}/${OM_ENCRYPT}OM${PLATFORM}/build"
export OPENMODELICALIBRARY="${OM_ROOT_WIN}/${OM_ENCRYPT}OM${PLATFORM}/build/lib/omlibrary"

export OMDEVWIN=${OMDEV}
export OMDEVMSYS=`cygpath -u ${OMDEV}`

# have OMDEV in Msys version
export OMDEV=${OMDEVMSYS}

# update OMDev
cd ${OMDEVMSYS}
git pull

# update OpenModelica
cd ${OM_ROOT}/${OM_ENCRYPT}OM${PLATFORM}
# an experimental PR build: the installer gets the _PR_NUMBER_experimental suffix and is
# uploaded to nightly-builds/PRbuilds/
if [ -n "${PR_NUMBER}" ]; then
  echo "Building experimental PR build: $OPENMODELICA_BRANCH!"
  export PR_NAME=_${OPENMODELICA_BRANCH}
  export PR_BUILD="PRbuilds/"
  # the previous build may have left this branch checked out and git does not fetch into
  # the current branch
  git checkout -f --detach || exit 1
  # the tags are needed for git describe
  git fetch --tags --force origin || exit 1
  # the head of the pull request, also when it comes from a fork or was force pushed
  git fetch --force origin "pull/${PR_NUMBER}/head:${OPENMODELICA_BRANCH}" || exit 1
else
  echo "Building $OPENMODELICA_BRANCH!"
  git fetch --force origin || exit 1
  git fetch --tags --force origin || exit 1
  if git rev-parse -q --verify "refs/remotes/origin/${OPENMODELICA_BRANCH}" > /dev/null; then
    # a branch: make the local branch the same as the one on origin
    git checkout -f -B "$OPENMODELICA_BRANCH" "origin/$OPENMODELICA_BRANCH" || exit 1
  else
    # a tag: the checkout is detached and there is nothing to pull
    git checkout -f --detach "$OPENMODELICA_BRANCH" || exit 1
  fi
fi
git checkout -f "$OPENMODELICA_BRANCH" || exit 1
git reset --hard "$OPENMODELICA_BRANCH" || exit 1
git submodule update --force --init --recursive || exit 1

# get the revision
export REVISION=`git describe --match "v*.*" --always`${PR_NAME}
export REVISION_SHORT=`git describe --match "v*.*" --always --abbrev=0`
# remove the starting v from the string
REVISION_SHORT="${REVISION_SHORT:1}"
export PRODUCT_VERSION=${REVISION_SHORT}
# strip the string after "-" to get just the version number
BEGIN=${PRODUCT_VERSION/-*/}
PRODUCT_VERSION=${PRODUCT_VERSION::${#BEGIN}}
# make a valid VIProductVersion
PRODUCT_VERSION=${PRODUCT_VERSION}.0
# The installer is named after the full revision, so each nightly build has its own registry keys
# and its own default directory and can be installed next to the other versions.
REVISION_FULL="${REVISION:1}"
# anything that is not built from a release tag is a nightly build for the installer
NSIS_NIGHTLY=""
if [ "${REVISION_FULL}" != "${REVISION_SHORT}" ]; then
  NSIS_NIGHTLY="//DOMNIGHTLY=1"
fi

# where the installer goes on build.openmodelica.org, below omc/builds/windows/, and which
# users guide it ships:
#  master or any other branch   nightly-builds/              the latest guide
#  a pull request               nightly-builds/PRbuilds/     the latest guide
#  maintenance/vX.Y             releases/X.Y/maintenance/    the guide of X.Y
#  a tag vX.Y.Z[-suffix]        releases/X.Y/Z[-suffix]/     the guide of X.Y
# followed by e/ for the encryption build and by the platform. OM_UPLOAD_DIR overrides the
# directory. A release directory holds one release, so it gets no OpenModelica-latest.exe link.
# On the server e is a link to encryption/, which holds the .htaccess that puts the encryption
# builds behind a password; see "make the directory on the server" below.
UPLOAD_DIR="nightly-builds/${PR_BUILD}"
UPLOAD_LATEST="yes"
DOC_VERSION=""
if [[ "${GIT_TAG}" =~ ^maintenance/v([0-9]+\.[0-9]+)$ ]]; then
  DOC_VERSION="${BASH_REMATCH[1]}"
  UPLOAD_DIR="releases/${DOC_VERSION}/maintenance/"
elif [[ "${GIT_TAG}" =~ ^v([0-9]+\.[0-9]+)\.([0-9]+[-.A-Za-z0-9]*)$ ]]; then
  DOC_VERSION="${BASH_REMATCH[1]}"
  UPLOAD_DIR="releases/${DOC_VERSION}/${BASH_REMATCH[2]}/"
  UPLOAD_LATEST=""
fi
if [ -n "${OM_UPLOAD_DIR}" ]; then
  UPLOAD_DIR="${OM_UPLOAD_DIR%/}/"
fi
REMOTE_ROOT="/var/www/build.openmodelica.org/omc/builds/windows"
REMOTE_DIR="${REMOTE_ROOT}/${UPLOAD_DIR}${OM_ENCRYPT}${PLATFORM}"
echo "The installer is uploaded to ${REMOTE_DIR}"

# Directory prefix
export OMC_INSTALL_PREFIX="${OM_ROOT}/OpenModelica_releases/${OM_ENCRYPT}${REVISION}/"
# file suffix
export OMC_FILE_PREFIX="OpenModelica-${REVISION}-${PLATFORM}${OM_ENCRYPT_SUFFIX}"
# make the file prefix
export OMC_INSTALL_FILE_PREFIX="${OMC_INSTALL_PREFIX}${OMC_FILE_PREFIX}"

# test if exists and exit if it does
if [ -f "${OMC_INSTALL_FILE_PREFIX}.exe" ]; then

echo "Revision ${OMC_INSTALL_FILE_PREFIX}.exe already exists! Check the server ..."

else

# clean
rm -rf ${OM_ROOT}/OpenModelica_releases/${OM_ENCRYPT}/v*
rm -rf build
git submodule foreach --recursive  "git fetch --tags --force && git reset --hard && git clean -fdxq -e /git -e /svn" || exit 1
git clean -fdxq -e OMSetup || exit 1
git status
git submodule status --recursive

# create the revision directory
mkdir -p ${OMC_INSTALL_PREFIX}

# update OpenModelicaSetup
cd ${OM_ROOT}/${OM_ENCRYPT}OM${PLATFORM}/OMSetup
git checkout master
git pull

# build OpenModelica
cd ${OM_ROOT}/${OM_ENCRYPT}OM${PLATFORM}
echo "Cleaning OpenModelica"
git clean -dfx
git submodule foreach --recursive git clean -dfx
rm -rf build_cmake/

echo "Building OpenModelica and OpenModelica libraries"
# make sure we break on error!
set -e

CMAKE_ENCRYPTION_FLAG="-DOM_ENABLE_ENCRYPTION=OFF"
if [ "${OM_ENABLE_ENCRYPTION}" = "yes" ]; then
  CMAKE_ENCRYPTION_FLAG="-DOM_ENABLE_ENCRYPTION=ON"
fi
# MAKETHREADS is passed in as "-jN"; cmake --build wants just N
CMAKE_BUILD_PARALLEL="${MAKETHREADS#-j}"
cmake -S . -B build_cmake -G "MSYS Makefiles" \
      -DCMAKE_BUILD_TYPE=Release \
      -DOM_USE_CCACHE=OFF \
      -DCMAKE_INSTALL_PREFIX=build \
      -DCMAKE_C_COMPILER=clang \
      -DCMAKE_CXX_COMPILER=clang++ \
      ${CMAKE_ENCRYPTION_FLAG}
cmake --build build_cmake --parallel ${CMAKE_BUILD_PARALLEL} --target install
cd ${OM_ROOT}/${OM_ENCRYPT}OM${PLATFORM}

# wget the html & pdf versions of OpenModelica users guide
cd ${OM_ROOT}/${OM_ENCRYPT}OM${PLATFORM}/build/share/doc/omc
# a maintenance build or a release ships the guide of its version; that one is published
# with the X.Y.0 release, until then (and for the nightly build) ship the latest guide
DOC_URL="https://openmodelica.org/doc"
DOC_ARCHIVE="openmodelica-doc-latest.tar.xz"
DOC_PDF="OpenModelicaUsersGuide-latest.pdf"
if [ -n "${DOC_VERSION}" ]; then
  if wget -q --spider --no-check-certificate "${DOC_URL}/openmodelica-doc-v${DOC_VERSION}.0.tar.xz"; then
    DOC_ARCHIVE="openmodelica-doc-v${DOC_VERSION}.0.tar.xz"
  fi
  if wget -q --spider --no-check-certificate "${DOC_URL}/OpenModelicaUsersGuide/OpenModelicaUsersGuide-${DOC_VERSION}.pdf"; then
    DOC_PDF="OpenModelicaUsersGuide-${DOC_VERSION}.pdf"
  fi
fi
wget --no-check-certificate "${DOC_URL}/${DOC_ARCHIVE}"
tar -xJf "${DOC_ARCHIVE}" --strip-components=2
rm "${DOC_ARCHIVE}"
# the installer makes its shortcut to OpenModelicaUsersGuide-latest.pdf
wget --no-check-certificate -O OpenModelicaUsersGuide-latest.pdf "${DOC_URL}/OpenModelicaUsersGuide/${DOC_PDF}"

# get Figaro - let's not do that for now as it has log4j inside
#cd ${OM_ROOT}/${OM_ENCRYPT}OM${PLATFORM}/build/share
# do not get it from sourceforge as it fails sometimes!
#wget --no-check-certificate -O jEdit4.5_VisualFigaro.zip https://sourceforge.net/p/visualfigaro/code/HEAD/tree/Trunk/Package/4_Packages_livrables/jEdit4.5_VisualFigaro.zip?format=raw
#wget --no-check-certificate -O jEdit4.5_VisualFigaro.zip https://build.openmodelica.org/omc/figaro/v1.12/jEdit4.5_VisualFigaro.zip
#unzip jEdit4.5_VisualFigaro.zip
#rm jEdit4.5_VisualFigaro.zip

# build the installer
cd ${OM_ROOT}/${OM_ENCRYPT}OM${PLATFORM}/OMSetup
rm -rf 	OMLibraries.nsh
# generate the list of files for the installer
python GenerateFilesList.py --MSYSRUNTIME="${MSYSRUNTIME}"
# make sure we have it in Windows version for the NSIS
export OMDEV=${OMDEVWIN}
# OpenModelicaSetup.nsi is UTF-8 without a BOM; on Windows makensis reads such a file in the ANSI code page
if ! makensis //INPUTCHARSET UTF8 //DMSYSRUNTIME="${MSYSRUNTIME}" //DOMVERSION="${REVISION_FULL}" ${NSIS_NIGHTLY} //DPRODUCTVERSION=${PRODUCT_VERSION} OpenModelicaSetup.nsi > trace.txt 2>&1 ; then
  cat trace.txt
  exit 1
fi

# sign the installer
if [ -n "${SIGN_ENABLED}" ]; then
 if ! sign_file OpenModelica.exe; then
  signing_failed "signing OpenModelica.exe failed"
 fi
fi

# move the installer
mv OpenModelica.exe ${OMC_INSTALL_FILE_PREFIX}.exe

# gather the svn log
cd ${OM_ROOT}/${OM_ENCRYPT}OM${PLATFORM}
git log --name-status --graph --submodule > ${OMC_INSTALL_FILE_PREFIX}-ChangeLog.txt

# make the readme
export DATESTR=`date +"%Y-%m-%d_%H-%M"`
echo "Automatic build of OpenModelica by *.openmodelica.org at date: ${DATESTR} from revision: ${REVISION}" >> ${OMC_INSTALL_FILE_PREFIX}-README.txt
echo " " >> ${OMC_INSTALL_FILE_PREFIX}-README.txt
echo "Read OpenModelica-${REVISION}-ChangeLog.txt for more info on changes." >> ${OMC_INSTALL_FILE_PREFIX}-README.txt
echo " " >> ${OMC_INSTALL_FILE_PREFIX}-README.txt
echo "See also (match revision ${REVISION} to build jobs):" >> ${OMC_INSTALL_FILE_PREFIX}-README.txt
echo "  https://test.openmodelica.org/hudson/" >> ${OMC_INSTALL_FILE_PREFIX}-README.txt
echo "  http://test.openmodelica.org/~marsj/MSL32/BuildModelRecursive.html" >> ${OMC_INSTALL_FILE_PREFIX}-README.txt
echo " " >> ${OMC_INSTALL_FILE_PREFIX}-README.txt
cat >> ${OMC_INSTALL_FILE_PREFIX}-README.txt <<DELIMITER
*Instructions to prepare test information if you find a bug:*

generate a .mos script file loading all libraries and files your model need call simulate.
// start .mos script
loadModel(Modelica);
loadFile("yourfile.mo");
simulate(YourModel);
// end .mos script

Start this .mos script in a shell with omc and use the debug flags
+d=dumpdaelow,optdaedump,bltdump,dumpindxdae,backenddaeinfo.
Redirect the output stream in file ( > log.txt)

A series of commands to run via cmd.exe
is given below. Note that z: is the drive
where your .mos script is:
c:\> z:
z:\> cd \path\to\script(.mos)\file\
z:\path\to\script(.mos)\file\> \path\to\OpenModelica\bin\omc.exe
+d=dumpdaelow,optdaedump,bltdump,dumpindxdae,backenddaeinfo
YourScriptFile.mos > log.txt 2>&1

Either send the log.txt file alongwith your bug
description to OpenModelica@ida.liu.se or file a
bug in our bug tracker:
  https://trac.openmodelica.org/OpenModelica

Happy testing!
DELIMITER
echo " " >> ${OMC_INSTALL_FILE_PREFIX}-README.txt
echo "Read more about OpenModelica at https://openmodelica.org" >> ${OMC_INSTALL_FILE_PREFIX}-README.txt
echo "Contact us at OpenModelica@ida.liu.se for further issues or questions." >> ${OMC_INSTALL_FILE_PREFIX}-README.txt

# make the testsuite-trace
#cd ${OM_ROOT}/${OM_ENCRYPT}OM${PLATFORM}
#echo "Running testsuite trace"
#make -f 'Makefile.omdev.mingw' ${MAKETHREADS} testlogwindows > tmpTime.log 2>&1

echo "Check Jenkins testserver for the testsuite trace here (match revision ${REVISION} to build jobs): " >> ${OMC_INSTALL_FILE_PREFIX}-testsuite-trace.txt
echo "  https://test.openmodelica.org/jenkins/" >> ${OMC_INSTALL_FILE_PREFIX}-testsuite-trace.txt
echo "  https://test.openmodelica.org/jenkins/job/OM_Win/lastBuild/console" >> ${OMC_INSTALL_FILE_PREFIX}-testsuite-trace.txt
#cat tmpTime.log >> ${OMC_INSTALL_FILE_PREFIX}-testsuite-trace.txt
#rm -f tmpTime.log

fi # end checking for if [ -f "${OMC_INSTALL_FILE_PREFIX}.exe" ]; then

ls -lah ${OMC_INSTALL_PREFIX}

cd ${OMC_INSTALL_PREFIX}

FILE_PATH=${REMOTE_DIR}/${OMC_FILE_PREFIX}.exe

# check if already on the server

SHOULD_COPY=false
ssh -i $HOME/.ssh/id_rsa -o UserKnownHostsFile=$HOME/.ssh/known_hosts -q ${SSHUSER}@build.openmodelica.org [[ -f $FILE_PATH ]] && SHOULD_COPY=false || SHOULD_COPY=true

if [ "${SHOULD_COPY}" = true ]; then

# make the directory on the server, the one of a new release does not exist yet, and move the
# previous build to the older location.
# An encryption build must not be downloadable without the password: its directory is
# encryption/ with the .htaccess of the nightly encryption builds in it and e is a link to that.
# Nothing is uploaded when the .htaccess is not there.
REMOTE_PROTECT=""
if [ -n "${OM_ENCRYPT}" ]; then
REMOTE_PROTECT="cd ${REMOTE_ROOT}/${UPLOAD_DIR} || exit 1
if [ ! -e encryption ]; then mkdir encryption || exit 1; fi
if [ ! -e e ] && [ ! -L e ]; then ln -s encryption e || exit 1; fi
if [ ! -f encryption/.htaccess ]; then cp ${REMOTE_ROOT}/nightly-builds/encryption/.htaccess encryption/.htaccess || exit 1; fi
if [ ! -s e/.htaccess ]; then echo 'ERROR: there is no .htaccess in ${REMOTE_ROOT}/${UPLOAD_DIR}e/'; exit 1; fi"
fi
if ! ssh -i $HOME/.ssh/id_rsa -o UserKnownHostsFile=$HOME/.ssh/known_hosts ${SSHUSER}@build.openmodelica.org <<ENDSSH
#commands to run on remote host
mkdir -p ${REMOTE_ROOT}/${UPLOAD_DIR} || exit 1
${REMOTE_PROTECT}
mkdir -p ${REMOTE_DIR}/older || exit 1
cd ${REMOTE_DIR}/ || exit 1
#rm -f older/*.* || true
mv -f OpenModelica* older/ || true
ENDSSH
then
  echo "ERROR: could not prepare ${REMOTE_DIR} on build.openmodelica.org, the installer is not uploaded"
  exit 1
fi
scp  -i $HOME/.ssh/id_rsa -o UserKnownHostsFile=$HOME/.ssh/known_hosts OpenModelica*${PLATFORM}* ${SSHUSER}@build.openmodelica.org:${REMOTE_DIR}/
ssh  -i $HOME/.ssh/id_rsa -o UserKnownHostsFile=$HOME/.ssh/known_hosts ${SSHUSER}@build.openmodelica.org <<ENDSSH
#commands to run on remote host
cd ${REMOTE_DIR}/ || exit 1
pwd
echo "md5sum ${OMC_FILE_PREFIX}.exe | cut -f 1 -d ' ' > ${OMC_FILE_PREFIX}.exe.md5sum"
md5sum ${OMC_FILE_PREFIX}.exe | cut -f 1 -d ' ' > ${OMC_FILE_PREFIX}.exe.md5sum
cat ${OMC_FILE_PREFIX}.exe.md5sum
if [ "${UPLOAD_LATEST}" = "yes" ]; then
  echo "ln -s ${OMC_FILE_PREFIX}.exe OpenModelica-latest.exe"
  ln -s ${OMC_FILE_PREFIX}.exe OpenModelica-latest.exe
  cp ${OMC_FILE_PREFIX}.exe.md5sum OpenModelica-latest.exe.md5sum
fi
ls -lah
ENDSSH

fi # if [ "${SHOULD_COPY}" = true ]; then

echo "All done!"
