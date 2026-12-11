import ftplib, io, pathlib, socket, time, sys
inbox=pathlib.Path(sys.argv[1]); before=set(inbox.iterdir())
server=sys.argv[2] if len(sys.argv)>2 else '127.0.0.1'
def connect(cls=ftplib.FTP):
    ftp=cls();ftp.trust_server_pasv_ipv4_address=True;ftp.connect(server,2121,timeout=5);ftp.login('1','test-password-only');return ftp
ftp=ftplib.FTP();ftp.connect(server,2121)
try:
    ftp.login('1','wrong');raise AssertionError('accepted wrong password')
except ftplib.error_perm: pass
ftp.close()
ftp=connect();advertised,_=ftplib.parse227(ftp.sendcmd('PASV'));assert advertised==ftp.sock.getpeername()[0],(advertised,ftp.sock.getpeername())
payload=b'FTP protocol fixture, not an image'
ftp.storbinary('STOR ../../DSC00001.JPG',io.BytesIO(payload));ftp.quit()
class ExtendedFTP(ftplib.FTP):
    def makepasv(self): return ftplib.parse229(self.sendcmd('EPSV'),self.sock.getpeername())
ftp=connect(ExtendedFTP);ftp.storbinary('STOR DSC00002.JPG',io.BytesIO(payload+b'2'));ftp.quit()
ftp=connect()
try:
    ftp.storbinary('STOR not-allowed.txt',io.BytesIO(b'x'));raise AssertionError('accepted non-image extension')
except ftplib.error_perm: pass
ftp.quit()
ftp=connect();conn=ftp.transfercmd('STOR partial.JPG');conn.sendall(b'partial');ftp.close();conn.close()
time.sleep(.3)
files=list(set(inbox.iterdir())-before);assert not any(p.suffix=='.part' for p in files),files
assert sorted(p.read_bytes() for p in files)==sorted([payload,payload+b'2'])
assert not any(p.name.startswith('DSC') for p in files)
print('PASS:',server,'login, actual PASV address, strict PASV upload, EPSV, atomic complete upload, safe paths, extension restriction, interrupted upload cleanup')
