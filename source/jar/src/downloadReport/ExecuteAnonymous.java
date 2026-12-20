package downloadReport;

import java.io.BufferedReader;
import java.io.ByteArrayInputStream;
import java.io.DataOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.FileReader;
import java.io.IOException;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.net.URLEncoder;
import java.nio.file.AtomicMoveNotSupportedException;
import java.nio.file.Files;
import java.nio.file.StandardCopyOption;
import java.util.Properties;

import javax.xml.parsers.DocumentBuilder;
import javax.xml.parsers.DocumentBuilderFactory;
import javax.xml.xpath.XPath;
import javax.xml.xpath.XPathConstants;
import javax.xml.xpath.XPathExpression;
import javax.xml.xpath.XPathFactory;

import org.json.simple.JSONObject;
import org.json.simple.parser.JSONParser;
import org.w3c.dom.Document;
import org.w3c.dom.NodeList;

/**
 * Executes anonymous Apex (Tooling API executeAnonymous). Used by Sniper for Salesforce: run.bat calls it once
 * for every script.
 *
 * Password:
 *   java -jar ExecuteAnonymous.jar <login url> <user name> <password+security token> <api version> <script file>
 *   SOAP login() gives the server url and the session id.
 *
 * OAuth (login in the browser in Sniper):
 *   java -jar ExecuteAnonymous.jar -oauth <properties file> <api version> <script file>
 *   The properties file is written by Sniper: instance_url, access_token, refresh_token, login_url, client_id,
 *   client_secret (refresh_token and client_secret may be empty).
 *   When Salesforce answers 401 (the session has expired) and there is a refresh token, a new access token is taken
 *   from <login_url>/services/oauth2/token (grant_type=refresh_token), written back to the properties file - so the
 *   next scripts use it - and the call is repeated once.
 *
 * Logout (end of run.bat, when "Log out automatically" is on in Sniper):
 *   java -jar ExecuteAnonymous.jar -revoke <properties file>
 *   Revokes the refresh token (Salesforce revokes also the access tokens issued with it). HTTP 400 means the token
 *   was not valid any more - also fine. Any other failure: a WARNING line and exit code 1.
 *
 * Output (stdout; run.bat appends it to general*.log): the response of executeAnonymous, then "res=" + the response.
 * Errors: an exception (stack trace on stderr), exit code 1.
 *
 * Build: ..\build.cmd (the source of the original jar was lost; the password mode was rewritten from its byte code
 * and works the same way).
 */
public class ExecuteAnonymous {

  static String gserverUrl;
  static String gapiversion;
  static String gaccessToken;

  public static void main(String[] args) throws Exception {
    if (args.length > 0 && "-oauth".equals(args[0])) {
      mainOAuth(args);
      return;
    }
    if (args.length > 0 && "-revoke".equals(args[0])) {
      mainRevoke(args);
      return;
    }
    String loginUrl = args[0];
    String userName = args[1];
    String password = args[2];
    gapiversion = args[3];
    String body = URLEncoder.encode(readScript(args[4]), "UTF-8");

    ExecuteAnonymous ea = new ExecuteAnonymous();
    ea.getSecurityTokenMethod1(loginUrl, userName, password);
    String res = ea.executeAnonymous(gserverUrl, gaccessToken, body);
    System.out.println("res=" + res);
  }

  // ---------------------------------------------------------------- OAuth

  private static void mainOAuth(String[] args) throws Exception {
    if (args.length < 4) {
      throw new IllegalArgumentException("Usage: java -jar ExecuteAnonymous.jar -oauth <properties file> <api version> <script file>");
    }
    File propertiesFile = new File(args[1]);
    gapiversion = args[2];
    String body = URLEncoder.encode(readScript(args[3]), "UTF-8");

    Properties p = loadProperties(propertiesFile);
    ExecuteAnonymous ea = new ExecuteAnonymous();
    HttpURLConnection c = ea.openExecuteAnonymous(required(p, "instance_url"), required(p, "access_token"), body);
    if (c.getResponseCode() == HttpURLConnection.HTTP_UNAUTHORIZED && !value(p, "refresh_token").isEmpty()) {
      c.disconnect();
      refreshAccessToken(p);
      storeProperties(p, propertiesFile);
      System.out.println("INFO: the OAuth access token had expired - a new one was obtained with the refresh token.");
      c = ea.openExecuteAnonymous(required(p, "instance_url"), required(p, "access_token"), body);
    }
    String res = ea.readResponse(c);
    System.out.println("res=" + res);
  }

  // logout at the end of run.bat: revokes the refresh token (and with it the access tokens issued with it)
  private static void mainRevoke(String[] args) throws Exception {
    if (args.length < 2) {
      throw new IllegalArgumentException("Usage: java -jar ExecuteAnonymous.jar -revoke <properties file>");
    }
    Properties p = loadProperties(new File(args[1]));
    String token = value(p, "refresh_token");
    if (token.isEmpty()) {
      token = value(p, "access_token");
    }
    if (token.isEmpty()) {
      System.out.println("INFO: no OAuth token to revoke.");
      return;
    }
    String warning = "WARNING: the OAuth tokens could not be revoked (%s). Revoke them in Salesforce: "
        + "Settings > Advanced User Details > OAuth Connected Apps, and delete the working folder.";
    int code;
    try {
      HttpURLConnection c = postForm(loginUrl(p) + "/services/oauth2/revoke", "token=" + URLEncoder.encode(token, "UTF-8"));
      code = c.getResponseCode();
      readAll(code < 400 ? c.getInputStream() : c.getErrorStream());
    } catch (IOException e) {
      System.out.println(String.format(warning, e.toString()));
      System.exit(1);
      return;
    }
    if (code == 200) {
      System.out.println("INFO: logged out of Salesforce - the OAuth tokens have been revoked.");
    } else if (code == 400) { // unsupported_token_type / invalid_token: already revoked or expired
      System.out.println("INFO: logged out of Salesforce - the OAuth tokens were not valid any more.");
    } else {
      System.out.println(String.format(warning, "HTTP " + code));
      System.exit(1);
    }
  }

  private static String loginUrl(Properties p) {
    String loginUrl = value(p, "login_url");
    if (loginUrl.isEmpty()) {
      loginUrl = "https://login.salesforce.com";
    }
    while (loginUrl.endsWith("/")) {
      loginUrl = loginUrl.substring(0, loginUrl.length() - 1);
    }
    return loginUrl;
  }

  private static HttpURLConnection postForm(String url, String form) throws IOException {
    HttpURLConnection c = (HttpURLConnection) new URL(url).openConnection();
    c.setRequestMethod("POST");
    c.setRequestProperty("Content-Type", "application/x-www-form-urlencoded");
    c.setRequestProperty("Accept", "application/json");
    c.setDoOutput(true);
    OutputStream out = c.getOutputStream();
    try {
      out.write(form.getBytes("UTF-8"));
    } finally {
      out.close();
    }
    return c;
  }

  private static String value(Properties p, String key) {
    String v = p.getProperty(key);
    return v == null ? "" : v.trim();
  }

  private static String required(Properties p, String key) {
    String v = value(p, key);
    if (v.isEmpty()) {
      throw new IllegalArgumentException("The OAuth properties file has no " + key + ". Log in again in Sniper.");
    }
    return v;
  }

  private static Properties loadProperties(File f) throws IOException {
    Properties p = new Properties();
    InputStream in = new FileInputStream(f);
    try {
      p.load(in);
    } finally {
      in.close();
    }
    return p;
  }

  // the new token goes to a temporary file first, then replaces the file: a script started at the same moment never
  // reads half of a file
  private static void storeProperties(Properties p, File f) throws IOException {
    File dir = f.getAbsoluteFile().getParentFile();
    File tmp = File.createTempFile(f.getName(), ".tmp", dir);
    OutputStream out = new FileOutputStream(tmp);
    try {
      p.store(out, "Salesforce OAuth tokens for ExecuteAnonymous.jar - SENSITIVE, deleted at the end of run.bat");
    } finally {
      out.close();
    }
    try {
      Files.move(tmp.toPath(), f.toPath(), StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE);
    } catch (AtomicMoveNotSupportedException e) {
      Files.move(tmp.toPath(), f.toPath(), StandardCopyOption.REPLACE_EXISTING);
    }
  }

  private static void refreshAccessToken(Properties p) throws Exception {
    String form = "grant_type=refresh_token"
        + "&refresh_token=" + URLEncoder.encode(value(p, "refresh_token"), "UTF-8")
        + "&client_id=" + URLEncoder.encode(value(p, "client_id"), "UTF-8");
    if (!value(p, "client_secret").isEmpty()) {
      form += "&client_secret=" + URLEncoder.encode(value(p, "client_secret"), "UTF-8");
    }

    HttpURLConnection c = postForm(loginUrl(p) + "/services/oauth2/token", form);
    int code = c.getResponseCode();
    String resp = readAll(code < 400 ? c.getInputStream() : c.getErrorStream());

    JSONObject j = null;
    try {
      Object o = new JSONParser().parse(resp);
      if (o instanceof JSONObject) {
        j = (JSONObject) o;
      }
    } catch (Exception e) {
      // not JSON - reported below
    }
    String accessToken = j == null ? null : (String) j.get("access_token");
    if (code != 200 || accessToken == null || accessToken.isEmpty()) {
      String err = resp;
      if (j != null && j.get("error_description") != null) {
        err = j.get("error") + ": " + j.get("error_description");
      }
      throw new IOException("The OAuth session has expired and could not be refreshed (HTTP " + code + ", " + err
          + "). Log in again in Sniper and generate the scripts again.");
    }
    p.setProperty("access_token", accessToken);
    String instanceUrl = (String) j.get("instance_url");
    if (instanceUrl != null && !instanceUrl.isEmpty()) {
      p.setProperty("instance_url", instanceUrl);
    }
    String refreshToken = (String) j.get("refresh_token"); // when the org rotates refresh tokens
    if (refreshToken != null && !refreshToken.isEmpty()) {
      p.setProperty("refresh_token", refreshToken);
    }
  }

  private static String readAll(InputStream is) throws IOException {
    if (is == null) {
      return "";
    }
    BufferedReader in = new BufferedReader(new InputStreamReader(is, "UTF-8"));
    StringBuilder sb = new StringBuilder();
    try {
      String line;
      while ((line = in.readLine()) != null) {
        sb.append(line);
      }
    } finally {
      in.close();
    }
    return sb.toString();
  }

  // ---------------------------------------------------------------- common (as in the original jar)

  private static String readScript(String fileName) throws IOException {
    String script = "";
    FileReader fr = new FileReader(fileName);
    BufferedReader br = new BufferedReader(fr);
    String line;
    while ((line = br.readLine()) != null) {
      script = script + line + "\n";
    }
    fr.close();
    return script;
  }

  private Document loadXMLFromString(String xml) throws Exception {
    DocumentBuilderFactory factory = DocumentBuilderFactory.newInstance();
    factory.setNamespaceAware(true);
    DocumentBuilder builder = factory.newDocumentBuilder();
    return builder.parse(new ByteArrayInputStream(xml.getBytes()));
  }

  // SOAP login: sets gserverUrl (https://host) and gaccessToken (session id)
  private void getSecurityTokenMethod1(String loginUrl, String userName, String password) throws Exception {
    String url = loginUrl + "/services/Soap/u/{VERSION}".replace("{VERSION}", gapiversion);
    HttpURLConnection c = (HttpURLConnection) new URL(url).openConnection();
    c.setRequestMethod("POST");
    c.setRequestProperty("Content-Type", "text/xml; charset=UTF-8");
    c.setRequestProperty("SOAPAction", "login");
    String request = "<?xml version=\"1.0\" encoding=\"utf-8\" ?><env:Envelope xmlns:xsd=\"http://www.w3.org/2001/XMLSchema\" xmlns:xsi=\"http://www.w3.org/2001/XMLSchema-instance\" xmlns:env=\"http://schemas.xmlsoap.org/soap/envelope/\"><env:Body><n1:login xmlns:n1=\"urn:partner.soap.sforce.com\"><n1:username>"
        + userName + "</n1:username>" + "<n1:password>" + password + "</n1:password>" + "</n1:login>" + "</env:Body>" + "</env:Envelope>";
    c.setDoOutput(true);
    DataOutputStream out = new DataOutputStream(c.getOutputStream());
    out.writeBytes(request);
    out.flush();
    out.close();
    c.getResponseCode();

    BufferedReader in = new BufferedReader(new InputStreamReader(c.getInputStream()));
    StringBuffer sb = new StringBuffer();
    String line;
    while ((line = in.readLine()) != null) {
      sb.append(line);
    }
    in.close();
    String response = sb.toString();
    response = response.replace("soapenv:", "");
    response = response.replace("xsi:", "");
    response = response.replace("<Envelope xmlns:soapenv=\"http://schemas.xmlsoap.org/soap/envelope/\" xmlns=\"urn:partner.soap.sforce.com\" xmlns:xsi=\"http://www.w3.org/2001/XMLSchema-instance\">", "<Envelope>");

    Document doc = loadXMLFromString(response);
    XPath xpath = XPathFactory.newInstance().newXPath();
    XPathExpression expr = xpath.compile("//serverUrl/text()");
    NodeList nodes = (NodeList) expr.evaluate(doc, XPathConstants.NODESET);
    String serverUrl = nodes.item(0).getNodeValue();
    expr = xpath.compile("//sessionId/text()");
    nodes = (NodeList) expr.evaluate(doc, XPathConstants.NODESET);
    String sessionId = nodes.item(0).getNodeValue();

    serverUrl = serverUrl.substring(0, serverUrl.indexOf("/services"));
    gserverUrl = serverUrl;
    gaccessToken = sessionId;
  }

  private HttpURLConnection openExecuteAnonymous(String serverUrl, String accessToken, String encodedBody) throws Exception {
    String url = serverUrl + "/services/data/v{VERSION}/tooling/executeAnonymous/?anonymousBody=".replace("{VERSION}", gapiversion) + encodedBody;
    HttpURLConnection c = (HttpURLConnection) new URL(url).openConnection();
    c.setRequestMethod("GET");
    c.setRequestProperty("Authorization", "Bearer " + accessToken);
    c.setDoOutput(true);
    c.getResponseCode();
    return c;
  }

  // prints and returns the response; an HTTP error ends in an IOException (as in the original jar)
  private String readResponse(HttpURLConnection c) throws Exception {
    BufferedReader in = new BufferedReader(new InputStreamReader(c.getInputStream()));
    StringBuffer sb = new StringBuffer();
    String line;
    while ((line = in.readLine()) != null) {
      sb.append(line);
    }
    in.close();
    System.out.println(sb.toString());
    return sb.toString();
  }

  private String executeAnonymous(String serverUrl, String accessToken, String encodedBody) throws Exception {
    return readResponse(openExecuteAnonymous(serverUrl, accessToken, encodedBody));
  }
}
