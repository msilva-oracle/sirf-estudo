package br.sirf.relatorios;

import com.sun.net.httpserver.HttpExchange;
import com.sun.net.httpserver.HttpServer;
import net.sf.jasperreports.engine.JRParameter;
import net.sf.jasperreports.engine.JasperCompileManager;
import net.sf.jasperreports.engine.JasperExportManager;
import net.sf.jasperreports.engine.JasperFillManager;
import net.sf.jasperreports.engine.JasperPrint;
import net.sf.jasperreports.engine.JasperReport;

import java.io.IOException;
import java.io.OutputStream;
import java.net.InetSocketAddress;
import java.net.URI;
import java.net.URLDecoder;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.security.MessageDigest;
import java.sql.Connection;
import java.sql.DriverManager;
import java.sql.PreparedStatement;
import java.sql.SQLException;
import java.time.LocalDate;
import java.time.format.DateTimeFormatter;
import java.time.format.DateTimeParseException;
import java.util.HashMap;
import java.util.Locale;
import java.util.Map;
import java.util.Properties;
import java.util.TimeZone;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.Executors;
import java.util.logging.Level;
import java.util.logging.Logger;
import java.util.regex.Pattern;

/**
 * Serviço de relatórios do SIRF: preenche relatórios JasperReports (.jrxml) direto no
 * PostgreSQL (Neon) e devolve o PDF.
 *
 * GET /saude                                   -> "ok" (para o Render saber que subiu)
 * GET /relatorios/{NOME}.pdf?P_CUNI_ID=..&...  -> PDF; todos os parâmetros P_* vão para o relatório
 *
 * Só a API do SIRF chama este serviço: toda chamada a /relatorios precisa do cabeçalho
 * X-Chave-Relatorios igual à variável RELATORIOS_CHAVE. O login do usuário continua na API.
 *
 * Variáveis de ambiente:
 *   DATABASE_URL       postgresql://usuario:senha@host/banco?sslmode=require (a mesma da API)
 *   RELATORIOS_CHAVE   segredo compartilhado com a API
 *   PORT               porta HTTP (o Render define; padrão 8080)
 *   RELATORIOS_DIR     pasta dos .jrxml (padrão: relatorios)
 */
public final class Servidor {

    private static final Logger LOG = Logger.getLogger("relatorios");
    private static final Pattern NOME_VALIDO = Pattern.compile("^[A-Z0-9_]{3,40}$");
    private static final Pattern PARAM_VALIDO = Pattern.compile("^P_[A-Z0-9_]{1,40}$");
    private static final Locale PT_BR = new Locale("pt", "BR");
    private static final TimeZone FUSO = TimeZone.getTimeZone("America/Sao_Paulo");

    private final Path pasta;
    private final byte[] chave;
    private final Conexao conexao;
    private final Map<String, JasperReport> compilados = new ConcurrentHashMap<>();

    Servidor(Path pasta, String chave, Conexao conexao) {
        this.pasta = pasta;
        this.chave = chave.getBytes(StandardCharsets.UTF_8);
        this.conexao = conexao;
    }

    public static void main(String[] args) throws Exception {
        TimeZone.setDefault(FUSO);
        String chave = exigir("RELATORIOS_CHAVE");
        if (chave.length() < 16) {
            throw new IllegalStateException("RELATORIOS_CHAVE precisa ter pelo menos 16 caracteres.");
        }
        Conexao conexao = Conexao.daUrl(exigir("DATABASE_URL"));
        Path pasta = Paths.get(System.getenv().getOrDefault("RELATORIOS_DIR", "relatorios"));
        int porta = Integer.parseInt(System.getenv().getOrDefault("PORT", "8080"));

        Servidor servidor = new Servidor(pasta, chave, conexao);
        servidor.compilarTodos();

        HttpServer http = HttpServer.create(new InetSocketAddress(porta), 0);
        http.createContext("/saude", t -> responder(t, 200, "text/plain", "ok".getBytes(StandardCharsets.UTF_8)));
        http.createContext("/relatorios/", servidor::atender);
        http.setExecutor(Executors.newFixedThreadPool(4));
        http.start();
        LOG.info("Serviço de relatórios na porta " + porta + " com " + servidor.compilados.keySet());
    }

    /** Compila os .jrxml na subida: erro de layout aparece no deploy, não na hora do atendimento. */
    void compilarTodos() throws Exception {
        try (var arquivos = Files.list(pasta)) {
            for (Path arq : (Iterable<Path>) arquivos.filter(p -> p.toString().endsWith(".jrxml"))::iterator) {
                String nome = arq.getFileName().toString().replace(".jrxml", "");
                compilados.put(nome, JasperCompileManager.compileReport(arq.toString()));
                LOG.info("Compilado: " + nome);
            }
        }
    }

    private void atender(HttpExchange t) throws IOException {
        try {
            if (!"GET".equals(t.getRequestMethod())) {
                erro(t, 405, "Use GET.");
                return;
            }
            String recebida = t.getRequestHeaders().getFirst("X-Chave-Relatorios");
            if (recebida == null || !MessageDigest.isEqual(chave, recebida.getBytes(StandardCharsets.UTF_8))) {
                erro(t, 401, "Chave inválida.");
                return;
            }
            URI uri = t.getRequestURI();
            String nome = uri.getPath().substring("/relatorios/".length()).replaceFirst("\\.pdf$", "");
            JasperReport relatorio = NOME_VALIDO.matcher(nome).matches() ? compilados.get(nome) : null;
            if (relatorio == null) {
                erro(t, 404, "Relatório " + nome + " não existe.");
                return;
            }

            Map<String, Object> params = lerParametros(uri.getRawQuery());
            Object data = params.get("P_DATA");
            if (data != null && !dataValida(data.toString())) {
                erro(t, 400, "P_DATA deve estar no formato dd/mm/aaaa.");
                return;
            }
            params.put(JRParameter.REPORT_LOCALE, PT_BR);
            params.put(JRParameter.REPORT_TIME_ZONE, FUSO);

            long inicio = System.currentTimeMillis();
            byte[] pdf;
            try (Connection conn = conexao.abrir()) {
                // Fuso por SET (o pooler do Neon não aceita "options" na conexão)
                try (var st = conn.createStatement()) {
                    st.execute("SET TIME ZONE 'America/Sao_Paulo'");
                }
                // Quem emitiu fica no histórico das funções do financeiro (como v('APP_USER') no APEX)
                try (PreparedStatement st = conn.prepareStatement("SELECT set_config('app.usuario', ?, false)")) {
                    st.setString(1, String.valueOf(params.getOrDefault("P_USUARIO", "RELATORIOS")));
                    st.execute();
                }
                JasperPrint impresso = JasperFillManager.fillReport(relatorio, params, conn);
                pdf = JasperExportManager.exportReportToPdf(impresso);
            }
            LOG.info(nome + " " + params.get("P_CUNI_ID") + " em " + (System.currentTimeMillis() - inicio) + " ms");
            t.getResponseHeaders().add("Content-Disposition", "inline; filename=\"" + nome + ".pdf\"");
            responder(t, 200, "application/pdf", pdf);
        } catch (Exception e) {
            LOG.log(Level.SEVERE, "Falha ao gerar relatório", e);
            erro(t, 500, "Falha ao gerar o relatório: " + e.getClass().getSimpleName());
        }
    }

    static Map<String, Object> lerParametros(String query) {
        Map<String, Object> params = new HashMap<>();
        if (query == null || query.isEmpty()) {
            return params;
        }
        for (String par : query.split("&")) {
            int i = par.indexOf('=');
            if (i <= 0) {
                continue;
            }
            String chave = URLDecoder.decode(par.substring(0, i), StandardCharsets.UTF_8);
            String valor = URLDecoder.decode(par.substring(i + 1), StandardCharsets.UTF_8);
            if (PARAM_VALIDO.matcher(chave).matches() && !valor.isEmpty() && valor.length() <= 4000) {
                params.put(chave, valor);
            }
        }
        return params;
    }

    static boolean dataValida(String texto) {
        try {
            LocalDate.parse(texto, DateTimeFormatter.ofPattern("dd/MM/uuuu"));
            return true;
        } catch (DateTimeParseException e) {
            return false;
        }
    }

    private static void erro(HttpExchange t, int status, String mensagem) throws IOException {
        String json = "{\"mensagem\":\"" + mensagem.replace("\\", "\\\\").replace("\"", "\\\"") + "\"}";
        responder(t, status, "application/json; charset=utf-8", json.getBytes(StandardCharsets.UTF_8));
    }

    private static void responder(HttpExchange t, int status, String tipo, byte[] corpo) throws IOException {
        t.getResponseHeaders().set("Content-Type", tipo);
        t.sendResponseHeaders(status, corpo.length);
        try (OutputStream out = t.getResponseBody()) {
            out.write(corpo);
        }
    }

    private static String exigir(String variavel) {
        String valor = System.getenv(variavel);
        if (valor == null || valor.isBlank()) {
            throw new IllegalStateException("Defina a variável de ambiente " + variavel + ".");
        }
        return valor.trim();
    }

    /** Converte a DATABASE_URL no formato do Neon/psycopg para JDBC. */
    static final class Conexao {
        final String jdbcUrl;
        final Properties props;

        Conexao(String jdbcUrl, Properties props) {
            this.jdbcUrl = jdbcUrl;
            this.props = props;
        }

        static Conexao daUrl(String url) {
            URI uri = URI.create(url.replaceFirst("^postgres(ql)?://", "http://"));
            Properties props = new Properties();
            String info = uri.getRawUserInfo();
            if (info != null) {
                int i = info.indexOf(':');
                props.setProperty("user", URLDecoder.decode(i < 0 ? info : info.substring(0, i), StandardCharsets.UTF_8));
                if (i >= 0) {
                    props.setProperty("password", URLDecoder.decode(info.substring(i + 1), StandardCharsets.UTF_8));
                }
            }
            if (uri.getRawQuery() != null) {
                for (String par : uri.getRawQuery().split("&")) {
                    String[] kv = par.split("=", 2);
                    // channel_binding é do libpq; o driver JDBC não conhece
                    if (kv.length == 2 && !kv[0].equals("channel_binding")) {
                        props.setProperty(kv[0], URLDecoder.decode(kv[1], StandardCharsets.UTF_8));
                    }
                }
            }
            props.setProperty("ApplicationName", "sirf-relatorios");
            String host = uri.getHost() + (uri.getPort() > 0 ? ":" + uri.getPort() : "");
            return new Conexao("jdbc:postgresql://" + host + uri.getRawPath(), props);
        }

        Connection abrir() throws SQLException {
            try {
                Class.forName("org.postgresql.Driver");
            } catch (ClassNotFoundException e) {
                throw new SQLException("Driver do PostgreSQL não está no classpath.", e);
            }
            return DriverManager.getConnection(jdbcUrl, props);
        }
    }
}
