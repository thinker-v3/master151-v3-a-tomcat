// Jenkins 首次启动引导（幂等，每次重启均安全执行）：
// 1) 创建管理员账号 admin 并开启登录鉴权；
// 2) 从环境变量注入 Gitea / 151 SSH 凭据（凭据不进 Git）；
// 3) 创建 tomcat-5-canary Pipeline Job（pipeline 定义来自 Gitea main 的 pipelines/tomcat-5/Jenkinsfile）。
import hudson.model.User
import hudson.model.ParametersDefinitionProperty
import hudson.model.StringParameterDefinition
import hudson.model.BooleanParameterDefinition
import hudson.model.ChoiceParameterDefinition
import hudson.security.FullControlOnceLoggedInAuthorizationStrategy
import hudson.security.HudsonPrivateSecurityRealm
import hudson.plugins.git.BranchSpec
import hudson.plugins.git.GitSCM
import hudson.plugins.git.UserRemoteConfig
import jenkins.model.Jenkins
import jenkins.model.JenkinsLocationConfiguration
import com.cloudbees.plugins.credentials.CredentialsScope
import com.cloudbees.plugins.credentials.SystemCredentialsProvider
import com.cloudbees.plugins.credentials.domains.Domain
import com.cloudbees.plugins.credentials.impl.UsernamePasswordCredentialsImpl
import com.cloudbees.jenkins.plugins.sshcredentials.impl.BasicSSHUserPrivateKey
import org.jenkinsci.plugins.workflow.cps.CpsScmFlowDefinition
import org.jenkinsci.plugins.workflow.job.WorkflowJob

def env = System.getenv()
def inst = Jenkins.instance
def log = { msg -> println "[tomcat-5 bootstrap] ${msg}" }

// 1. 管理员账号
def adminPass = env.JENKINS_ADMIN_PASSWORD ?: 'Jenkins151'
if (inst.getSecurityRealm() instanceof HudsonPrivateSecurityRealm) {
  if (!inst.getSecurityRealm().getUser('admin')) {
    inst.getSecurityRealm().createAccount('admin', adminPass)
    log('created admin user')
  }
} else {
  def realm = new HudsonPrivateSecurityRealm(false)
  realm.createAccount('admin', adminPass)
  inst.setSecurityRealm(realm)
  def strategy = new FullControlOnceLoggedInAuthorizationStrategy()
  strategy.setAllowAnonymousRead(false)
  inst.setAuthorizationStrategy(strategy)
  log('configured security realm and authorization')
}

// 2. 凭据（幂等）
def store = SystemCredentialsProvider.getInstance().getStore()
def domain = Domain.global()
def existing = store.getCredentials(domain).collectEntries { [(it.id): it] }

if (!existing.containsKey('gitea-cred')) {
  store.addCredentials(domain, new UsernamePasswordCredentialsImpl(
    CredentialsScope.GLOBAL, 'gitea-cred', 'Gitea master151-v3-a-tomcat',
    'giteaadmin', env.GITEA_TOKEN ?: ''))
  log('created credential gitea-cred')
}

if (env.NODE151_SSH_KEY && !existing.containsKey('node151-ssh')) {
  def keySource = new BasicSSHUserPrivateKey.DirectEntryPrivateKeySource(env.NODE151_SSH_KEY)
  store.addCredentials(domain, new BasicSSHUserPrivateKey(
    CredentialsScope.GLOBAL, 'node151-ssh', 'root', keySource, '', 'master151-v3 root SSH'))
  log('created credential node151-ssh')
}

// 3. Jenkins URL
def loc = inst.getDescriptorByType(JenkinsLocationConfiguration)
loc.setUrl('http://10.20.50.151:30099/')

// 4. Pipeline Job
def jobName = 'tomcat-5-canary'
def job = inst.getItemByFullName(jobName) as WorkflowJob
if (job == null) {
  job = inst.createProject(WorkflowJob.class, jobName)
  log("created job ${jobName}")
}
def remote = new UserRemoteConfig(
  'http://10.20.50.151:30085/giteaadmin/master151-v3-a-tomcat.git',
  null, null, 'gitea-cred')
def scm = new GitSCM(
  GitSCM.createRepoList(remote.url, remote.credentialsId),
  [new BranchSpec('*/main')],
  null, null, [])
job.setDefinition(new CpsScmFlowDefinition(scm, 'pipelines/tomcat-5/Jenkinsfile'))
// 显式注册参数：使 Job 在首次构建前即可通过 buildWithParameters 触发
job.addProperty(new ParametersDefinitionProperty(
  new StringParameterDefinition('APP_VERSION', 'v1', '人类可读版本号 vN'),
  new ChoiceParameterDefinition('ACTION', ['deploy', 'rollback', 'status'] as String[], 'deploy=构建镜像并金丝雀发布'),
  new BooleanParameterDefinition('TRAFFIC', true, '金丝雀期间持续打流量供 Prometheus 判定')
))
job.save()
inst.save()
log('bootstrap done')
