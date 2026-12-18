# Serviço de relatórios do SIRF (JasperReports) - imagem para o Render
# 1) build com Maven
FROM maven:3.9-eclipse-temurin-17 AS build
WORKDIR /src
COPY pom.xml .
RUN mvn -q -B dependency:go-offline
COPY src ./src
RUN mvn -q -B package -DskipTests

# 2) só o Java para rodar
FROM eclipse-temurin:17-jre
WORKDIR /app
COPY --from=build /src/target/sirf-relatorios.jar ./sirf-relatorios.jar
COPY --from=build /src/target/lib ./lib
COPY relatorios ./relatorios
ENV RELATORIOS_DIR=/app/relatorios \
    TZ=America/Sao_Paulo \
    JAVA_TOOL_OPTIONS="-XX:MaxRAMPercentage=70 -Djava.awt.headless=true -Dfile.encoding=UTF-8"
EXPOSE 8080
CMD ["java", "-jar", "sirf-relatorios.jar"]
