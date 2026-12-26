#!/bin/sh
TN=test2
CMD=./pca
CABITS=2048
CERTBITS=2048
PCA_ROOT=./ca_regress

TMPNAM=regress-tmp
function die {
	local _rc=$1; shift
	local _msg=$*
	echo $_msg >&2
	rm -f $TMPNAM.*
	exit $_rc
}

function runit {
	local _exp=$1; shift
	local _cmd=$*
	local _tf=`mktemp $TMPNAM.XXXXXX || die 1 "runit: mktemp"`
	local _rc
	echo -n "Running Command: '$_cmd' "
	$_cmd >$_tf 2>&1
	_rc=$?
	if [ $_rc -ne $_exp ]; then
		echo "Error"
		echo "Expecting $_exp Got $_rc"
		echo "Output:"
		cat $_tf
		rm -f $_tf
		die 1 ""
	fi
	echo "Success"
	rm -f $_tf
}

function testit {
	local _exp=$1; shift
	local _cmd=$*
	local _tf=`mktemp $TMPNAM.XXXXXXX || die 1 "testit: mktemp"`
	local _rc
	echo -n "Testing Command: '$_cmd' "
	$_cmd >$_tf 2>&1
	_rc=$?
	if [ $_rc -ne 0 ]; then
		echo "Error"
		echo "Command exited with $_rc"
		echo "Output:"
		cat $_tf
		rm -f $_tf
		die 1 ""
	fi
	_out=`cat $_tf`
	if [ "$_exp" != "$_out" ]; then
		echo "Error"
		echo "Expecting $_exp"
		echo "Got       $_out"
		rm -f $_tf
		die 1 ""
	fi
	echo "Success"
	rm -f $_tf
	set +x
}

export PCA_ROOT=$PCA_ROOT
# clean up from last failure
rm -rf $PCA_ROOT/$TN

runit 0 ${CMD} $TN init
#runit 1 ${CMD} $TN init

runit 0 ${CMD} $TN config list macros
runit 0 ${CMD} $TN config list policy
runit 0 ${CMD} $TN config list extension

# macro / policy / extension all use the same function
#testit "CAHOME=$HOME/.pca/$TN" ${CMD} $TN config get macro -key CAHOME
#testit "$HOME/.pca/$TN" ${CMD} $TN config get macro -key CAHOME -value
testit "TEST10=\"10\"" ${CMD} $TN config set macro -a -key TEST10 -value 10
testit "TEST10=\"11 12\"" ${CMD} $TN config set macro -key TEST10 -value "11 12"
testit "" ${CMD} $TN config set macro -d -key TEST10
testit "" ${CMD} $TN config get macro -key TEST10

# create a root cert
runit 0 ${CMD} $TN create root -days 10 -bits ${CABITS} -or "testCA"
runit 1 ${CMD} $TN create root -days 10 -bits ${CABITS} -or "testCA"
runit 0 ${CMD} $TN create root -days 10 -bits ${CABITS} -or "testCA" -force
runit 0 ${CMD} $TN show root
testit "root-test2: subject= /O=testCA" ${CMD} $TN show root -subject

# concurrent chain exports, with failing runs mixed in, must all match
_ref=`mktemp $TMPNAM.XXXXXXX || die 1 "mktemp"`
runit 0 ${CMD} $TN export cert -name root-$TN -file ${_ref} -overwrite -chain
echo -n "Testing concurrent chain exports "
for _r in 1 2 3 4 5; do
	for _i in 1 2 3 4 5 6; do
		${CMD} $TN export cert -name root-$TN -file ${_ref}.$_i -overwrite -chain >/dev/null 2>&1 &
		${CMD} $TN export cert -name nonexistent -file ${_ref}.x$_i >/dev/null 2>&1 &
	done
	wait
	for _i in 1 2 3 4 5 6; do
		cmp -s ${_ref} ${_ref}.$_i || die 1 "Error: concurrent chain export differs"
	done
	rm -f ${_ref}.*
done
echo "Success"
rm -f ${_ref}

# create cert without a subject then sign it and add the subject
_key=`mktemp $TMPNAM.XXXXXXX || die 1 "mktemp"`
_csr=`mktemp $TMPNAM.XXXXXXX || die 1 "mktemp"`
openssl req -new -newkey rsa:2048 -nodes -keyout ${_key} -subj "/" -addext "subjectAltName = critical,DNS:nosubj.example.com" -out ${_csr}
runit 0 ${CMD} $TN import req -name nosubj.example.com -file ${_csr}
rm -f ${_key}
rm -f ${_csr}
runit 0 ${CMD} $TN sign -name nosubj.example.com -subj "/CN=nosubj.example.com"
testit "nosubj.example.com: subject= /CN=nosubj.example.com" ${CMD} $TN show certs -name nosubj.example.com -subject
runit 0 ${CMD} $TN delete cert -name nosubj.example.com

# create a request
runit 0 ${CMD} $TN create req -name sunny -newkey ${CERTBITS} -days 5 -cn sunny.example.com -or "testCA" -san DNS=bright.example.com
testit "sunny: subject=/O=testCA/CN=sunny.example.com" ${CMD} $TN show req -name sunny
runit 0 ${CMD} $TN sign -name sunny
runit 0 ${CMD} $TN show cert -name sunny
runit 0 ${CMD} $TN show cert -name sunny -subject
runit 0 ${CMD} $TN show cert -name sunny -expire
runit 0 ${CMD} $TN show cert -name sunny -subjecthash
runit 0 ${CMD} $TN show cert -name sunny -issuer
runit 0 ${CMD} $TN show cert -name sunny -issuerhash

# test chain
runit 0 ${CMD} $TN create chain

# export PKCS12
_of=`mktemp $TMPNAM.XXXXXXX || die 1 "mktemp"`
runit 1 ${CMD} $TN export pkcs12 -name sunny -pass "letmein" -file $_of
runit 0 ${CMD} $TN export pkcs12 -name sunny -pass "letmein" -file $_of -overwrite
_tf=`mktemp $TMPNAM.XXXXXXX || die 1 "mktemp"`
echo "letmein" > $_tf
runit 0 ${CMD} $TN export pkcs12 -name sunny -pass file:$_tf -file $_of -overwrite
runit 0 'echo "letemin" | ${CMD} '$TN export pkcs12 -name sunny -pass -  -overwrite
runit 0 ${CMD} $TN export pkcs12 -name sunny -pass file:$_tf -file $_of -overwrite -chain

# test CRL
runit 0 ${CMD} $TN create crl
runit 0 ${CMD} $TN show crl
runit 0 ${CMD} $TN show crl -issuer
runit 0 ${CMD} $TN show crl -hash
runit 0 ${CMD} $TN show crl -fingerprint
runit 0 ${CMD} $TN show crl -num
runit 0 ${CMD} $TN show crl -last
runit 0 ${CMD} $TN show crl -next

# revoke cert
runit 0 ${CMD} $TN revoke -name sunny
# refresh crl
runit 0 ${CMD} $TN create crl
runit 0 ${CMD} $TN show crl

# cleanup sunny
runit 1 ${CMD} $TN delete req
runit 0 ${CMD} $TN delete req -name sunny
runit 0 ${CMD} $TN delete key -name sunny
runit 0 ${CMD} $TN delete cert -name sunny
testit "" ${CMD} $TN show cert -client -subject
testit "" ${CMD} $TN show req

# work on req options
runit 0 ${CMD} $TN create req -name cloudy -newkey ${CERTBITS} -days 5 -cn cloudy.example.com -or "testCA" -ou "testDiv" -ct NoPlace -sp NoWhere -co XX -em bitbucket@cloudy.example.com -san DNS=sad.example.com
testit "cloudy: subject=/C=XX/ST=NoWhere/L=NoPlace/O=testCA/OU=testDiv/CN=cloudy.example.com/emailAddress=bitbucket@cloudy.example.com" ${CMD} $TN show req -name cloudy
runit 0 ${CMD} $TN sign -name cloudy -sign
#testit "CA:TRUE,pathlen:1" ${CMD} $TN 'show cert -name cloudy | egrep "CA:[TF][RA]" | tr -d " "'

runit 0 ${CMD} $TN config sign -name cloudy
runit 0 ${CMD} $TN create req -name sunny -newkey ${CERTBITS} -days 5 -cn sunny.example.com -or "testCA" -san DNS=bright.example.com
runit 0 ${CMD} $TN sign -name sunny
testit "sunny: issuer= /C=XX/ST=NoWhere/L=NoPlace/O=testCA/OU=testDiv/CN=cloudy.example.com/emailAddress=bitbucket@cloudy.example.com" ${CMD} $TN show cert -name sunny -issuer
runit 0 'echo "letemin" | ${CMD} '$TN export pkcs12 -name sunny -pass - -chain -overwrite

# resign an existing cert
runit 0 ${CMD} $TN resign -name cloudy


die 0 "Complete Success"

