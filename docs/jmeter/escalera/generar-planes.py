"""Genera los planes JMeter de la escalera para el repo Spring Cloud.

Uso (desde la raiz del repo): python docs/jmeter/escalera/generar-planes.py docs/jmeter
Si cambias la peticion o las aserciones, cambia este archivo y regenera: los 5 .jmx salen de aqui.
"""
import os
import sys

TEMPLATE = """<?xml version="1.0" encoding="UTF-8"?>
<jmeterTestPlan version="1.2" properties="5.0" jmeter="5.6.3">
  <hashTree>
    <TestPlan guiclass="TestPlanGui" testclass="TestPlan" testname="{title}" enabled="true">
      <stringProp name="TestPlan.comments">Prueba de carga de POST /api/notifications a traves del gateway (Spring Cloud). Envio sincrono: cada 200 significa que el SMTP (Mailpit) ya acepto el correo. Todo se parametriza con -J en modo CLI. Con -Jsample_variables=instance el CSV agrega la replica que atendio cada peticion (verificacion del balanceo). Ver docs/jmeter/escalera/README.md</stringProp>
      <boolProp name="TestPlan.functional_mode">false</boolProp>
      <boolProp name="TestPlan.tearDown_on_shutdown">true</boolProp>
      <boolProp name="TestPlan.serialize_threadgroups">false</boolProp>
      <elementProp name="TestPlan.user_defined_variables" elementType="Arguments" guiclass="ArgumentsPanel" testclass="Arguments" testname="User Defined Variables" enabled="true">
        <collectionProp name="Arguments.arguments">
{args}
        </collectionProp>
      </elementProp>
      <stringProp name="TestPlan.user_define_classpath"></stringProp>
    </TestPlan>
    <hashTree>
      <HeaderManager guiclass="HeaderPanel" testclass="HeaderManager" testname="HTTP Header Manager" enabled="true">
        <collectionProp name="HeaderManager.headers">
          <elementProp name="" elementType="Header">
            <stringProp name="Header.name">Content-Type</stringProp>
            <stringProp name="Header.value">application/json</stringProp>
          </elementProp>
          <elementProp name="" elementType="Header">
            <stringProp name="Header.name">Accept</stringProp>
            <stringProp name="Header.value">application/json</stringProp>
          </elementProp>
        </collectionProp>
      </HeaderManager>
      <hashTree/>
      <SetupThreadGroup guiclass="SetupThreadGroupGui" testclass="SetupThreadGroup" testname="setUp - health check del gateway" enabled="true">
        <stringProp name="ThreadGroup.on_sample_error">continue</stringProp>
        <elementProp name="ThreadGroup.main_controller" elementType="LoopController" guiclass="LoopControlPanel" testclass="LoopController" testname="Loop Controller" enabled="true">
          <boolProp name="LoopController.continue_forever">false</boolProp>
          <stringProp name="LoopController.loops">1</stringProp>
        </elementProp>
        <stringProp name="ThreadGroup.num_threads">1</stringProp>
        <stringProp name="ThreadGroup.ramp_time">1</stringProp>
        <boolProp name="ThreadGroup.scheduler">false</boolProp>
        <stringProp name="ThreadGroup.duration"></stringProp>
        <stringProp name="ThreadGroup.delay"></stringProp>
        <boolProp name="ThreadGroup.same_user_on_next_iteration">true</boolProp>
      </SetupThreadGroup>
      <hashTree>
        <HTTPSamplerProxy guiclass="HttpTestSampleGui" testclass="HTTPSamplerProxy" testname="GET /actuator/health" enabled="true">
          <boolProp name="HTTPSampler.postBodyRaw">false</boolProp>
          <elementProp name="HTTPsampler.Arguments" elementType="Arguments" guiclass="HTTPArgumentsPanel" testclass="Arguments" testname="User Defined Variables" enabled="true">
            <collectionProp name="Arguments.arguments"/>
          </elementProp>
          <stringProp name="HTTPSampler.domain"></stringProp>
          <stringProp name="HTTPSampler.port"></stringProp>
          <stringProp name="HTTPSampler.protocol"></stringProp>
          <stringProp name="HTTPSampler.contentEncoding">UTF-8</stringProp>
          <stringProp name="HTTPSampler.path">${{BASE_URL}}/actuator/health</stringProp>
          <stringProp name="HTTPSampler.method">GET</stringProp>
          <boolProp name="HTTPSampler.follow_redirects">true</boolProp>
          <boolProp name="HTTPSampler.auto_redirects">false</boolProp>
          <boolProp name="HTTPSampler.use_keepalive">true</boolProp>
          <boolProp name="HTTPSampler.DO_MULTIPART_POST">false</boolProp>
          <stringProp name="HTTPSampler.connect_timeout">${{CONNECT_TIMEOUT}}</stringProp>
          <stringProp name="HTTPSampler.response_timeout">${{RESPONSE_TIMEOUT}}</stringProp>
        </HTTPSamplerProxy>
        <hashTree>
          <ResponseAssertion guiclass="AssertionGui" testclass="ResponseAssertion" testname="health = UP" enabled="true">
            <collectionProp name="Asserion.test_strings">
              <stringProp name="statusUp">"status":"UP"</stringProp>
            </collectionProp>
            <stringProp name="Assertion.custom_message">El gateway no responde UP. En Container Apps con min-replicas 0 puede estar dormido: repite la peticion para despertarlo.</stringProp>
            <stringProp name="Assertion.test_field">Assertion.response_data</stringProp>
            <boolProp name="Assertion.assume_success">false</boolProp>
            <intProp name="Assertion.test_type">16</intProp>
          </ResponseAssertion>
          <hashTree/>
        </hashTree>
      </hashTree>
      <ThreadGroup guiclass="ThreadGroupGui" testclass="ThreadGroup" testname="Send Notification - carga" enabled="true">
        <stringProp name="ThreadGroup.on_sample_error">continue</stringProp>
        <elementProp name="ThreadGroup.main_controller" elementType="LoopController" guiclass="LoopControlPanel" testclass="LoopController" testname="Loop Controller" enabled="true">
          <boolProp name="LoopController.continue_forever">false</boolProp>
          <stringProp name="LoopController.loops">${{LOOPS}}</stringProp>
        </elementProp>
        <stringProp name="ThreadGroup.num_threads">${{THREADS}}</stringProp>
        <stringProp name="ThreadGroup.ramp_time">${{RAMP_UP}}</stringProp>
        <boolProp name="ThreadGroup.scheduler">false</boolProp>
        <stringProp name="ThreadGroup.duration"></stringProp>
        <stringProp name="ThreadGroup.delay"></stringProp>
        <boolProp name="ThreadGroup.same_user_on_next_iteration">true</boolProp>
      </ThreadGroup>
      <hashTree>
        <HTTPSamplerProxy guiclass="HttpTestSampleGui" testclass="HTTPSamplerProxy" testname="POST /api/notifications" enabled="true">
          <boolProp name="HTTPSampler.postBodyRaw">true</boolProp>
          <elementProp name="HTTPsampler.Arguments" elementType="Arguments">
            <collectionProp name="Arguments.arguments">
              <elementProp name="" elementType="HTTPArgument">
                <boolProp name="HTTPArgument.always_encode">false</boolProp>
                <stringProp name="Argument.value">{{
  "email": "cliente${{__counter(FALSE,)}}@${{MAIL_DOMAIN}}",
  "subject": "Notificacion de factura",
  "documentType": "${{DOCUMENT_TYPE}}",
  "message": "Estimado cliente, su factura del periodo 2026-01 por valor de $2.468,00 ya se encuentra disponible. Referencia: ${{__UUID()}}. Este es un mensaje automatico, por favor no responder."
}}</stringProp>
                <stringProp name="Argument.metadata">=</stringProp>
              </elementProp>
            </collectionProp>
          </elementProp>
          <stringProp name="HTTPSampler.domain"></stringProp>
          <stringProp name="HTTPSampler.port"></stringProp>
          <stringProp name="HTTPSampler.protocol"></stringProp>
          <stringProp name="HTTPSampler.contentEncoding">UTF-8</stringProp>
          <stringProp name="HTTPSampler.path">${{BASE_URL}}/api/notifications</stringProp>
          <stringProp name="HTTPSampler.method">POST</stringProp>
          <boolProp name="HTTPSampler.follow_redirects">true</boolProp>
          <boolProp name="HTTPSampler.auto_redirects">false</boolProp>
          <boolProp name="HTTPSampler.use_keepalive">true</boolProp>
          <boolProp name="HTTPSampler.DO_MULTIPART_POST">false</boolProp>
          <stringProp name="HTTPSampler.connect_timeout">${{CONNECT_TIMEOUT}}</stringProp>
          <stringProp name="HTTPSampler.response_timeout">${{RESPONSE_TIMEOUT}}</stringProp>
        </HTTPSamplerProxy>
        <hashTree>
          <ResponseAssertion guiclass="AssertionGui" testclass="ResponseAssertion" testname="Status 200" enabled="true">
            <collectionProp name="Asserion.test_strings">
              <stringProp name="49586">200</stringProp>
            </collectionProp>
            <stringProp name="Assertion.custom_message">503 = el SMTP (Mailpit) rechazo o no respondio; 5xx del gateway = sin instancias de notification-service en Eureka</stringProp>
            <stringProp name="Assertion.test_field">Assertion.response_code</stringProp>
            <boolProp name="Assertion.assume_success">false</boolProp>
            <intProp name="Assertion.test_type">8</intProp>
          </ResponseAssertion>
          <hashTree/>
          <ResponseAssertion guiclass="AssertionGui" testclass="ResponseAssertion" testname="mensaje = Notification sent" enabled="true">
            <collectionProp name="Asserion.test_strings">
              <stringProp name="sent">Notification sent with message ID</stringProp>
            </collectionProp>
            <stringProp name="Assertion.custom_message"></stringProp>
            <stringProp name="Assertion.test_field">Assertion.response_data</stringProp>
            <boolProp name="Assertion.assume_success">false</boolProp>
            <intProp name="Assertion.test_type">16</intProp>
          </ResponseAssertion>
          <hashTree/>
          <JSONPostProcessor guiclass="JSONPostProcessorGui" testclass="JSONPostProcessor" testname="extraer instance (replica que atendio)" enabled="true">
            <stringProp name="JSONPostProcessor.referenceNames">instance</stringProp>
            <stringProp name="JSONPostProcessor.jsonPathExprs">$.instance</stringProp>
            <stringProp name="JSONPostProcessor.match_numbers">1</stringProp>
            <stringProp name="JSONPostProcessor.defaultValues">SIN_INSTANCIA</stringProp>
          </JSONPostProcessor>
          <hashTree/>
          <UniformRandomTimer guiclass="UniformRandomTimerGui" testclass="UniformRandomTimer" testname="think time" enabled="true">
            <stringProp name="ConstantTimer.delay">${{THINK_TIME}}</stringProp>
            <stringProp name="RandomTimer.range">100</stringProp>
          </UniformRandomTimer>
          <hashTree/>
        </hashTree>
      </hashTree>
      <ResultCollector guiclass="SummaryReport" testclass="ResultCollector" testname="Summary Report" enabled="true">
        <boolProp name="ResultCollector.error_logging">false</boolProp>
        <objProp>
          <name>saveConfig</name>
          <value class="SampleSaveConfiguration">
            <time>true</time>
            <latency>true</latency>
            <timestamp>true</timestamp>
            <success>true</success>
            <label>true</label>
            <code>true</code>
            <message>true</message>
            <threadName>true</threadName>
            <dataType>true</dataType>
            <encoding>false</encoding>
            <assertions>true</assertions>
            <subresults>true</subresults>
            <responseData>false</responseData>
            <samplerData>false</samplerData>
            <xml>false</xml>
            <fieldNames>true</fieldNames>
            <responseHeaders>false</responseHeaders>
            <requestHeaders>false</requestHeaders>
            <responseDataOnError>true</responseDataOnError>
            <saveAssertionResultsFailureMessage>true</saveAssertionResultsFailureMessage>
            <assertionsResultsToSave>0</assertionsResultsToSave>
            <bytes>true</bytes>
            <sentBytes>true</sentBytes>
            <threadCounts>true</threadCounts>
            <idleTime>true</idleTime>
            <connectTime>true</connectTime>
          </value>
        </objProp>
        <stringProp name="filename">{filename}</stringProp>
      </ResultCollector>
      <hashTree/>
    </hashTree>
  </hashTree>
</jmeterTestPlan>
"""

ARG = """          <elementProp name="{name}" elementType="Argument">
            <stringProp name="Argument.name">{name}</stringProp>
            <stringProp name="Argument.value">${{__P({prop},{default})}}</stringProp>
            <stringProp name="Argument.metadata">=</stringProp>
          </elementProp>"""


def args(threads, ramp, loops):
    values = [
        ("BASE_URL", "baseUrl", "http://localhost:8090"),
        ("MAIL_DOMAIN", "mailDomain", "mailpit.test"),
        ("DOCUMENT_TYPE", "documentType", "PDF"),
        ("THREADS", "threads", threads),
        ("RAMP_UP", "rampUp", ramp),
        ("LOOPS", "loops", loops),
        ("THINK_TIME", "thinkTime", 0),
        ("CONNECT_TIMEOUT", "connectTimeout", 10000),
        ("RESPONSE_TIMEOUT", "responseTimeout", 60000),
    ]
    return "\n".join(ARG.format(name=n, prop=p, default=d) for n, p, d in values)


STEPS = [
    ("01", 500, 10, 20, 50, "linea base y calentamiento"),
    ("02", 2000, 20, 40, 100, "concurrencia sostenida"),
    ("03", 5000, 25, 60, 200, "presion sobre gateway, Eureka y SMTP"),
    ("04", 20000, 40, 120, 500, "techo; exige MP_MAX_MESSAGES >= 30000"),
]


def write(path, text):
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write(text)


def main(base):
    escalera = os.path.join(base, "escalera")
    os.makedirs(escalera, exist_ok=True)
    write(os.path.join(base, "send-notification.jmx"), TEMPLATE.format(
        title="Send Notification - plan generico (parametrizar con -J)",
        args=args(10, 10, 50),
        filename="${__P(resultsDir,results)}/send-notification-${__time(yyyyMMdd-HHmmss)}.csv"))
    for num, total, threads, ramp, loops, what in STEPS:
        title = f"Escalon {total} - {threads} hilos x {loops} loops (rampUp {ramp}s) - {what}"
        filename = (f"${{__P(resultsDir,results)}}/${{__P(config,1-1)}}/{total}/"
                    f"{num}-{total}-${{__P(config,1-1)}}-${{__time(yyyyMMdd-HHmmss)}}.csv")
        write(os.path.join(escalera, f"{num}-{total}-send-notification.jmx"),
              TEMPLATE.format(title=title, args=args(threads, ramp, loops), filename=filename))
    print("ok")


if __name__ == "__main__":
    main(sys.argv[1])
