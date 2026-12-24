<%@ page contentType="text/html;charset=UTF-8" language="java" %>
<% String version = System.getenv().getOrDefault("APP_VERSION", "v1"); %>
<!doctype html>
<html lang="zh-CN">
<head><meta charset="utf-8"><title>tomcat-2</title></head>
<body>
<h1>tomcat-2</h1>
<p>Version: <%= version %></p>
<p>This page can be packaged by the CI/CD pipeline into a custom image.</p>
</body>
</html>
