<%@ page contentType="text/html;charset=UTF-8" language="java" %>
<% String version = System.getenv().getOrDefault("APP_VERSION", "v1"); %>
<% String build = System.getenv().getOrDefault("BUILD_SHA", "unknown"); %>
<!doctype html>
<html lang="zh-CN">
<head><meta charset="utf-8"><title>tomcat-2</title></head>
<body>
<h1>tomcat-2</h1>
<p>Version: <%= version %></p>
<p>Build: <%= build %></p>
<p>Image: custom OCI image built from pipelines/tomcat-2/app/Dockerfile</p>
<p>Release: immutable commit-SHA image build &amp; GitOps rollout · canary verified</p>
</body>
</html>
