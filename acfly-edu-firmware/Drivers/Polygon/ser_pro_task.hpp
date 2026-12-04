#ifndef SER_PRO_TASK_H
#define SER_PRO_TASK_H

#include <stdint.h>

#define COMPILE_BLOCK    (1)
#define COMPILE_CAR      (2)


typedef struct {
	uint8_t mode;		//非0为RC控制
	uint8_t control;	//0为定点，1为定高
}PolygonMode;


#define PROTOCOL_COMPILE_DEV        COMPILE_CAR
#define OTA_DEBUG     0

#ifdef __cplusplus
extern "C"{
#endif

int ota_write_frim(uint8_t *buf, int len);
void Ctrl_Type_Pack(uint8_t *buf, int len);
void Action_Type_Pack(uint8_t *buf, int len);
void Setting_Type_Pack(uint8_t *buf, int len);
void Factory_Type_Pack(uint8_t *buf, int len);
void Ota_Type_Pack(uint8_t *buf, int len);
void Server_Pack_Parer(uint8_t *buf, int len);
uint16_t server_recv_cb(uint8_t *buf, uint16_t len);
void ser_potocol_task(void* arg);
void Dev_Deconnect_Check(int car_mode);
int Pz_Studio_ACK(uint8_t *buf, uint16_t len);



#ifdef __cplusplus
}
#endif









#endif

