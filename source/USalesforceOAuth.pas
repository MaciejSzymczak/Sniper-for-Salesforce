unit USalesforceOAuth;

{ OAuth 2.0 login to Salesforce for a desktop app: Web Server flow with PKCE.
  1. Sniper listens on http://localhost:1717/OauthRedirect and opens the browser:
     <login url>/services/oauth2/authorize?response_type=code&client_id=...&code_challenge=...
  2. The user logs in (MFA / SSO work as usual), Salesforce redirects the browser to
     http://localhost:1717/OauthRedirect?code=...&state=...  - the listener takes the code.
  3. The code is exchanged for tokens: POST <login url>/services/oauth2/token.

  No Connected App has to be created: by default the login uses the client id of Salesforce CLI
  (PlatformCLI), which exists in every org with exactly this callback URL - the same way Data Loader
  uses its own built-in app. In Login History the login is shown as Salesforce CLI.
  An org which blocks it can give its own Connected App (callback http://localhost:1717/OauthRedirect,
  scopes api + refresh_token, no secret required) - the client id goes to the registry value
  OAuthClientId (HKCU\SOFTWARE\Software Factory\ScriptGenerator).

  Windows only, no extra DLLs: CryptoAPI (random bytes, SHA-256), WinSock (listener), WinInet (HTTPS). }

interface

uses
  Windows, SysUtils;

const
  OAUTH_CALLBACK_PORT = 1717;
  OAUTH_CALLBACK_PATH = '/OauthRedirect';
  OAUTH_REDIRECT_URI  = 'http://localhost:1717/OauthRedirect';
  OAUTH_TIMEOUT_SEC   = 300;
  OAUTH_DEFAULT_CLIENT_ID = 'PlatformCLI'; // Salesforce CLI, built into every org

type
  TOAuthTokens = record
    AccessToken  : string;
    RefreshToken : string;
    InstanceUrl  : string;
    IdUrl        : string;
  end;

  EOAuthCancelled = class(Exception);

// 'login.salesforce.com', 'https://mydomain.my.salesforce.com/' -> 'https://host'
function OAuthNormalizeLoginUrl(const LoginUrl : string) : string;

// The whole login: browser, callback, token exchange. Raises EOAuthCancelled when Cancel becomes true
// (it is checked while waiting; the UI keeps working), Exception on any error or after OAUTH_TIMEOUT_SEC.
function OAuthBrowserLogin(const LoginUrl, ClientId, ClientSecret : string; var Cancel : boolean) : TOAuthTokens;

// Logout: revokes the token (a refresh token revokes also the access tokens issued with it).
// True: revoked; False: the token was not valid any more (HTTP 400); Exception: network or other error.
function OAuthRevoke(const LoginUrl, Token : string) : boolean;

// helpers, public for tests
function Base64UrlEncode(const Data : string) : string;
function Sha256(const Data : string) : string;
function RandomBytes(Count : integer) : string;
function UrlEncode(const S : string) : string;
function UrlDecode(const S : string) : string;
function JsonGetString(const Json, Key : string) : string;
function OAuthWaitForCode(Port : integer; const CallbackPath, ExpectedState, OpenUrl : string;
                          TimeoutSec : integer; var Cancel : boolean) : string;
function HttpsPostForm(const Url, Body : string; var StatusCode : integer) : string;

implementation

uses
  WinSock, WinInet, ShellApi, Forms;

{ ---------- CryptoAPI ---------- }

const
  PROV_RSA_AES        = 24;
  CRYPT_VERIFYCONTEXT = $F0000000;
  CALG_SHA_256        = $0000800C;
  HP_HASHVAL          = 2;

function CryptAcquireContextA(var phProv : THandle; pszContainer, pszProvider : PAnsiChar; dwProvType, dwFlags : DWORD) : BOOL; stdcall; external 'advapi32.dll';
function CryptReleaseContext(hProv : THandle; dwFlags : DWORD) : BOOL; stdcall; external 'advapi32.dll';
function CryptGenRandom(hProv : THandle; dwLen : DWORD; pbBuffer : Pointer) : BOOL; stdcall; external 'advapi32.dll';
function CryptCreateHash(hProv : THandle; Algid : DWORD; hKey : THandle; dwFlags : DWORD; var phHash : THandle) : BOOL; stdcall; external 'advapi32.dll';
function CryptHashData(hHash : THandle; pbData : Pointer; dwDataLen, dwFlags : DWORD) : BOOL; stdcall; external 'advapi32.dll';
function CryptGetHashParam(hHash : THandle; dwParam : DWORD; pbData : Pointer; var pdwDataLen : DWORD; dwFlags : DWORD) : BOOL; stdcall; external 'advapi32.dll';
function CryptDestroyHash(hHash : THandle) : BOOL; stdcall; external 'advapi32.dll';

function AcquireProvider : THandle;
begin
  if not CryptAcquireContextA(result, nil, nil, PROV_RSA_AES, CRYPT_VERIFYCONTEXT) then
    raise Exception.CreateFmt('Windows CryptoAPI is not available (error %d).', [GetLastError]);
end;

function RandomBytes(Count : integer) : string;
var prov : THandle;
begin
  SetLength(result, Count);
  prov := AcquireProvider;
  try
    if not CryptGenRandom(prov, Count, PChar(result)) then
      raise Exception.CreateFmt('Random numbers could not be generated (error %d).', [GetLastError]);
  finally
    CryptReleaseContext(prov, 0);
  end;
end;

function Sha256(const Data : string) : string;
var prov, hash : THandle;
    len : DWORD;
begin
  prov := AcquireProvider;
  try
    if not CryptCreateHash(prov, CALG_SHA_256, 0, 0, hash) then
      raise Exception.CreateFmt('SHA-256 is not available (error %d).', [GetLastError]);
    try
      if (Length(Data) > 0) and not CryptHashData(hash, PChar(Data), Length(Data), 0) then
        raise Exception.CreateFmt('SHA-256 failed (error %d).', [GetLastError]);
      len := 32;
      SetLength(result, len);
      if not CryptGetHashParam(hash, HP_HASHVAL, PChar(result), len, 0) then
        raise Exception.CreateFmt('SHA-256 failed (error %d).', [GetLastError]);
      SetLength(result, len);
    finally
      CryptDestroyHash(hash);
    end;
  finally
    CryptReleaseContext(prov, 0);
  end;
end;

{ ---------- encoding ---------- }

function Base64UrlEncode(const Data : string) : string;
const
  T = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_';
var
  i, n, b : integer;
begin
  // RFC 4648 section 5, without padding (as PKCE requires)
  result := '';
  n := Length(Data);
  i := 1;
  while i <= n do begin
    b := Ord(Data[i]) shl 16;
    if i + 1 <= n then b := b or (Ord(Data[i + 1]) shl 8);
    if i + 2 <= n then b := b or Ord(Data[i + 2]);
    result := result + T[((b shr 18) and 63) + 1] + T[((b shr 12) and 63) + 1];
    if i + 1 <= n then result := result + T[((b shr 6) and 63) + 1];
    if i + 2 <= n then result := result + T[(b and 63) + 1];
    Inc(i, 3);
  end;
end;

function UrlEncode(const S : string) : string;
var i : integer;
begin
  result := '';
  for i := 1 to Length(S) do
    if S[i] in ['A'..'Z', 'a'..'z', '0'..'9', '-', '.', '_', '~'] then
      result := result + S[i]
    else
      result := result + '%' + IntToHex(Ord(S[i]), 2);
end;

function UrlDecode(const S : string) : string;
var i, v : integer;
begin
  result := '';
  i := 1;
  while i <= Length(S) do begin
    if S[i] = '+' then
      result := result + ' '
    else if (S[i] = '%') and (i + 2 <= Length(S)) and TryStrToInt('$' + Copy(S, i + 1, 2), v) then begin
      result := result + Chr(v);
      Inc(i, 2);
    end else
      result := result + S[i];
    Inc(i);
  end;
end;

// value of a string field of a flat JSON object, '' when missing (enough for the token response)
function JsonGetString(const Json, Key : string) : string;
var i, p, v : integer;
    c : char;
begin
  result := '';
  p := Pos('"' + Key + '"', Json);
  if p = 0 then exit;
  i := p + Length(Key) + 2;
  while (i <= Length(Json)) and (Json[i] in [' ', #9, #13, #10]) do Inc(i);
  if (i > Length(Json)) or (Json[i] <> ':') then exit;
  Inc(i);
  while (i <= Length(Json)) and (Json[i] in [' ', #9, #13, #10]) do Inc(i);
  if (i > Length(Json)) or (Json[i] <> '"') then exit;
  Inc(i);
  while i <= Length(Json) do begin
    c := Json[i];
    if c = '"' then exit;
    if (c = '\') and (i < Length(Json)) then begin
      Inc(i);
      c := Json[i];
      case c of
        'n': result := result + #10;
        'r': result := result + #13;
        't': result := result + #9;
        'b': result := result + #8;
        'f': result := result + #12;
        'u': begin
               if TryStrToInt('$' + Copy(Json, i + 1, 4), v) and (v < 128) then
                 result := result + Chr(v)
               else
                 result := result + '?';
               Inc(i, 4);
             end;
      else
        result := result + c; // \"  \\  \/
      end;
    end else
      result := result + c;
    Inc(i);
  end;
  result := ''; // not terminated
end;

function HtmlEscape(const S : string) : string;
begin
  result := StringReplace(S, '&', '&amp;', [rfReplaceAll]);
  result := StringReplace(result, '<', '&lt;', [rfReplaceAll]);
  result := StringReplace(result, '>', '&gt;', [rfReplaceAll]);
  result := StringReplace(result, '"', '&quot;', [rfReplaceAll]);
end;

function QueryParam(const Query, Name : string) : string;
var rest, pair : string;
    p : integer;
begin
  result := '';
  rest := Query;
  while rest <> '' do begin
    p := Pos('&', rest);
    if p = 0 then begin pair := rest; rest := ''; end
    else begin pair := Copy(rest, 1, p - 1); rest := Copy(rest, p + 1, MaxInt); end;
    p := Pos('=', pair);
    if (p > 0) and SameText(UrlDecode(Copy(pair, 1, p - 1)), Name) then begin
      result := UrlDecode(Copy(pair, p + 1, MaxInt));
      exit;
    end;
  end;
end;

function OAuthNormalizeLoginUrl(const LoginUrl : string) : string;
var p : integer;
begin
  result := Trim(LoginUrl);
  if result = '' then result := 'https://login.salesforce.com';
  p := Pos('://', result);
  if p > 0 then result := Copy(result, p + 3, MaxInt); // Salesforce is https only
  p := Pos('/', result);
  if p > 0 then result := Copy(result, 1, p - 1);
  result := 'https://' + result;
end;

{ ---------- callback listener ---------- }

const
  SO_EXCLUSIVEADDRUSE = -5; // = not SO_REUSEADDR

procedure SendReply(s : TSocket; const Status, Message : string);
var page, resp : string;
begin
  page := '<!doctype html><html><head><meta charset="utf-8"><title>Sniper for Salesforce</title></head>' +
          '<body style="font-family:Segoe UI,Arial,sans-serif;margin:3em"><h2>Sniper for Salesforce</h2><p>' +
          HtmlEscape(Message) + '</p></body></html>';
  resp := 'HTTP/1.1 ' + Status + #13#10 +
          'Content-Type: text/html; charset=utf-8'#13#10 +
          'Content-Length: ' + IntToStr(Length(page)) + #13#10 +
          'Cache-Control: no-store'#13#10 +
          'Connection: close'#13#10#13#10 + page;
  send(s, PChar(resp)^, Length(resp), 0);
end;

function OAuthWaitForCode(Port : integer; const CallbackPath, ExpectedState, OpenUrl : string;
                          TimeoutSec : integer; var Cancel : boolean) : string;
var wsa : TWSAData;
    ls, cs : TSocket;
    addr : TSockAddrIn;
    fds : TFDSet;
    tv : TTimeVal;
    started : cardinal;
    buf : array[0..4095] of char;
    n, opt, p : integer;
    req, chunk, line, reqPath, query, code, err, errDesc : string;
begin
  result := '';
  if WSAStartup($0202, wsa) <> 0 then
    raise Exception.Create('WinSock could not be started.');
  ls := INVALID_SOCKET;
  try
    ls := socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    if ls = INVALID_SOCKET then
      raise Exception.CreateFmt('Socket error %d.', [WSAGetLastError]);
    opt := 1;
    setsockopt(ls, SOL_SOCKET, SO_EXCLUSIVEADDRUSE, PChar(@opt), SizeOf(opt));
    FillChar(addr, SizeOf(addr), 0);
    addr.sin_family := AF_INET;
    addr.sin_port := htons(Port);
    addr.sin_addr.S_addr := inet_addr('127.0.0.1');
    if bind(ls, addr, SizeOf(addr)) <> 0 then
      raise Exception.CreateFmt('Port %d is already in use (another OAuth login, e.g. Salesforce CLI, may be waiting). ' +
                                'Close it and try again.', [Port]);
    if listen(ls, 5) <> 0 then
      raise Exception.CreateFmt('Socket error %d.', [WSAGetLastError]);

    if OpenUrl <> '' then
      if ShellExecute(0, 'open', PChar(OpenUrl), nil, nil, SW_SHOWNORMAL) <= 32 then
        raise Exception.Create('The browser could not be opened.');

    started := GetTickCount;
    while result = '' do begin
      if Cancel or Application.Terminated then
        raise EOAuthCancelled.Create('Login cancelled.');
      if GetTickCount - started > cardinal(TimeoutSec) * 1000 then
        raise Exception.CreateFmt('No answer from the browser within %d minutes.', [TimeoutSec div 60]);

      FD_ZERO(fds);
      FD_SET(ls, fds);
      tv.tv_sec := 0;
      tv.tv_usec := 200000;
      if select(0, @fds, nil, nil, @tv) > 0 then begin
        cs := accept(ls, nil, nil);
        if cs <> INVALID_SOCKET then
        try
          opt := 5000;
          setsockopt(cs, SOL_SOCKET, SO_RCVTIMEO, PChar(@opt), SizeOf(opt));
          req := '';
          repeat
            n := recv(cs, buf, SizeOf(buf), 0);
            if n > 0 then begin
              SetString(chunk, buf, n);
              req := req + chunk;
            end;
          until (n <= 0) or (Pos(#13#10#13#10, req) > 0) or (Length(req) > 65536);

          // request line: GET /OauthRedirect?code=...&state=... HTTP/1.1
          p := Pos(#13#10, req);
          if p > 0 then line := Copy(req, 1, p - 1) else line := req;
          if Copy(line, 1, 4) <> 'GET ' then begin
            SendReply(cs, '400 Bad Request', 'Bad request.');
            Continue;
          end;
          line := Copy(line, 5, MaxInt);
          p := Pos(' ', line);
          if p > 0 then line := Copy(line, 1, p - 1);
          p := Pos('?', line);
          if p > 0 then begin reqPath := Copy(line, 1, p - 1); query := Copy(line, p + 1, MaxInt); end
          else begin reqPath := line; query := ''; end;
          if not SameText(reqPath, CallbackPath) then begin // e.g. /favicon.ico
            SendReply(cs, '404 Not Found', 'Not found.');
            Continue;
          end;
          // an answer to another login (or a request of anybody else) - ignore it and keep waiting
          if QueryParam(query, 'state') <> ExpectedState then begin
            SendReply(cs, '400 Bad Request', 'This answer does not belong to the login started in Sniper.');
            Continue;
          end;

          err := QueryParam(query, 'error');
          if err <> '' then begin
            errDesc := QueryParam(query, 'error_description');
            SendReply(cs, '200 OK', 'Login failed: ' + err + ' ' + errDesc);
            raise Exception.Create('Salesforce refused the login: ' + err + #13#10 + errDesc);
          end;
          code := QueryParam(query, 'code');
          if code = '' then begin
            SendReply(cs, '400 Bad Request', 'No authorization code in the answer.');
            raise Exception.Create('Salesforce answered without an authorization code.');
          end;
          SendReply(cs, '200 OK', 'Login successful. You can close this tab and go back to Sniper.');
          result := code;
        finally
          closesocket(cs);
        end;
      end;
      Application.ProcessMessages;
    end;
  finally
    if ls <> INVALID_SOCKET then closesocket(ls);
    WSACleanup;
  end;
end;

{ ---------- HTTPS ---------- }

function InetError(const What : string) : Exception;
var e : DWORD;
    hint : string;
begin
  e := GetLastError;
  case e of
    12002: hint := 'timeout';
    12007: hint := 'server name could not be resolved - check the Salesforce Url';
    12029: hint := 'could not connect - check the network / proxy';
    12157, 12175: hint := 'secure channel (TLS) error';
  else
    hint := SysErrorMessage(e);
  end;
  result := Exception.CreateFmt('%s failed (WinInet error %d: %s).', [What, e, hint]);
end;

function HttpsPostForm(const Url, Body : string; var StatusCode : integer) : string;
var hInet, hConn, hReq : HINTERNET;
    host, objectName, headers, s : string;
    p : integer;
    buf : array[0..8191] of char;
    bytesRead, code, len, idx : DWORD;
begin
  result := '';
  StatusCode := 0;
  if not SameText(Copy(Url, 1, 8), 'https://') then
    raise Exception.Create('Only https:// addresses are supported: ' + Url);
  s := Copy(Url, 9, MaxInt);
  p := Pos('/', s);
  if p = 0 then begin host := s; objectName := '/'; end
  else begin host := Copy(s, 1, p - 1); objectName := Copy(s, p, MaxInt); end;

  hInet := InternetOpen('Sniper for Salesforce', INTERNET_OPEN_TYPE_PRECONFIG, nil, nil, 0);
  if hInet = nil then raise InetError('InternetOpen');
  try
    hConn := InternetConnect(hInet, PChar(host), INTERNET_DEFAULT_HTTPS_PORT, nil, nil, INTERNET_SERVICE_HTTP, 0, 0);
    if hConn = nil then raise InetError('Connection to ' + host);
    try
      hReq := HttpOpenRequest(hConn, 'POST', PChar(objectName), nil, nil, nil,
                INTERNET_FLAG_SECURE or INTERNET_FLAG_RELOAD or INTERNET_FLAG_NO_CACHE_WRITE or
                INTERNET_FLAG_PRAGMA_NOCACHE or INTERNET_FLAG_NO_COOKIES or INTERNET_FLAG_NO_UI, 0);
      if hReq = nil then raise InetError('Request to ' + host);
      try
        headers := 'Content-Type: application/x-www-form-urlencoded'#13#10'Accept: application/json'#13#10;
        if not HttpSendRequest(hReq, PChar(headers), Length(headers), PChar(Body), Length(Body)) then
          raise InetError('Request to ' + host);
        len := SizeOf(code);
        idx := 0;
        if HttpQueryInfo(hReq, HTTP_QUERY_STATUS_CODE or HTTP_QUERY_FLAG_NUMBER, @code, len, idx) then
          StatusCode := code;
        while InternetReadFile(hReq, @buf, SizeOf(buf), bytesRead) and (bytesRead > 0) do begin
          SetString(s, buf, bytesRead);
          result := result + s;
        end;
      finally
        InternetCloseHandle(hReq);
      end;
    finally
      InternetCloseHandle(hConn);
    end;
  finally
    InternetCloseHandle(hInet);
  end;
end;

{ ---------- logout ---------- }

function OAuthRevoke(const LoginUrl, Token : string) : boolean;
var status : integer;
    resp : string;
begin
  resp := HttpsPostForm(OAuthNormalizeLoginUrl(LoginUrl) + '/services/oauth2/revoke', 'token=' + UrlEncode(Token), status);
  if status = 200 then
    result := true
  else if status = 400 then // unsupported_token_type / invalid_token: already revoked or expired
    result := false
  else
    raise Exception.CreateFmt('Salesforce answered HTTP %d: %s', [status, Copy(resp, 1, 300)]);
end;

{ ---------- the login ---------- }

function OAuthBrowserLogin(const LoginUrl, ClientId, ClientSecret : string; var Cancel : boolean) : TOAuthTokens;
var base, verifier, state, authUrl, code, body, resp, err : string;
    status : integer;
begin
  if Trim(ClientId) = '' then
    raise Exception.Create('No OAuth client id.');
  base := OAuthNormalizeLoginUrl(LoginUrl);
  verifier := Base64UrlEncode(RandomBytes(32)); // PKCE: 43 characters
  state := Base64UrlEncode(RandomBytes(16));
  authUrl := base + '/services/oauth2/authorize?response_type=code' +
             '&client_id=' + UrlEncode(Trim(ClientId)) +
             '&redirect_uri=' + UrlEncode(OAUTH_REDIRECT_URI) +
             '&code_challenge=' + Base64UrlEncode(Sha256(verifier)) +
             '&code_challenge_method=S256' +
             '&state=' + state;

  code := OAuthWaitForCode(OAUTH_CALLBACK_PORT, OAUTH_CALLBACK_PATH, state, authUrl, OAUTH_TIMEOUT_SEC, Cancel);

  body := 'grant_type=authorization_code' +
          '&code=' + UrlEncode(code) +
          '&client_id=' + UrlEncode(Trim(ClientId)) +
          '&redirect_uri=' + UrlEncode(OAUTH_REDIRECT_URI) +
          '&code_verifier=' + verifier;
  if Trim(ClientSecret) <> '' then
    body := body + '&client_secret=' + UrlEncode(Trim(ClientSecret));
  resp := HttpsPostForm(base + '/services/oauth2/token', body, status);

  result.AccessToken  := JsonGetString(resp, 'access_token');
  result.RefreshToken := JsonGetString(resp, 'refresh_token');
  result.InstanceUrl  := JsonGetString(resp, 'instance_url');
  result.IdUrl        := JsonGetString(resp, 'id');
  if (status <> 200) or (result.AccessToken = '') or (result.InstanceUrl = '') then begin
    err := JsonGetString(resp, 'error_description');
    if err = '' then err := JsonGetString(resp, 'error');
    if err = '' then err := Copy(resp, 1, 300);
    raise Exception.CreateFmt('Salesforce did not issue a token (HTTP %d): %s', [status, err]);
  end;
end;

end.
