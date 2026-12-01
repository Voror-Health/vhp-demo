<%@ page contentType="text/html; charset=UTF-8" pageEncoding="UTF-8" session="true" %>
<%
    // VHP demo box (vhp-demo/install.sh, phase apps): the open front page, reached as
    // /demo-landing.jsp?access_token=<one of the tokens below>. It shows the demo credentials, which open the panel
    // (/index.html, Tomcat BASIC auth) and the apps. The values in double braces are filled in by the install.
    String accessToken = request.getParameter("access_token");
    String validToken1 = "f5424fb7-da3e-43de-b34c-a3dc8166dad8";
    String validToken2 = "b7c8d6fb-da5e-44de-a67c-a2fc8266dab9";
    if (accessToken == null ||
        (!accessToken.equals(validToken1) && !accessToken.equals(validToken2))) {
        response.sendError(HttpServletResponse.SC_FORBIDDEN, "Invalid Token");
        return;
    }
%>
<!DOCTYPE HTML>
<!--
	Hypothesis by Pixelarity
	pixelarity.com | hello@pixelarity.com
	License: pixelarity.com/license
-->
<html>
<head>
	<title>Voror Health Technologies Ltd</title>
	<meta charset="utf-8" />
	<meta name="viewport" content="width=device-width, initial-scale=1, user-scalable=no" />
	<script src="https://kit.fontawesome.com/5e060efa87.js" crossorigin="anonymous"></script>
	<link rel="stylesheet" href="assets/css/main.css" />
</head>
<body>
	<div id="wrapper">
		<section id="one" class="main alt">
			<header class="accent1">
				<h1>Voror Health Platform</h1>
				<h2>Demo and Developer Instance</h2>
			</header>
		</section>

		<div id="wrapper">
		<section id="banner">
			<div class="content secondary">
				<h2>Demo credentials</h2>
				<div class="inner"></div>
				<div class="credentials-box">
					<div class="copy-container">
						<h3>Demo Username: {{DEMO_USER}}</h3><br>
						<button class="copy-button" onclick="copyToClipboard('{{DEMO_USER}}')">Copy</button>
					</div>
					<br><br><br>
					<div class="copy-container">
						<h3>Demo Password: {{DEMO_PASSWORD}}</h3><br>
						<button class="copy-button" onclick="copyToClipboard('{{DEMO_PASSWORD}}')">Copy</button>
					</div>
				</div>
				<br><br><br>
				<h3><a href="/index.html" target="_blank">Navigate to the main demo page.</a></h3>
			</div>
		</section>
		</div>
	</div>

	<script src="assets/js/jquery.min.js"></script>
	<script src="assets/js/jquery.dropotron.min.js"></script>
	<script src="assets/js/jquery.selectorr.min.js"></script>
	<script src="assets/js/jquery.scrollex.min.js"></script>
	<script src="assets/js/jquery.scrolly.min.js"></script>
	<script src="assets/js/browser.min.js"></script>
	<script src="assets/js/breakpoints.min.js"></script>
	<script src="assets/js/util.js"></script>
	<script src="assets/js/main.js"></script>
	<script src="assets/js/misc.js"></script>
</body>
</html>
