#ifndef __POLYGON_H
#define __POLYGON_H
#include <stdint.h>
#include "FreeRTOS.h"
#include "task.h"

#include "block_ctrl.hpp"
#include "block_ctrl_dev.hpp"
#include "condition_and_event.hpp"
#include "server_protocol.hpp"
#include "frame.hpp"
#include "AES.hpp"
#include "mycrc16.hpp"
#include "potocol_aes_crypt_ecb.hpp"
#include "ser_pro_task.hpp"

#include "pzstudio_unpack.hpp"

typedef enum {
	atage_mode 		= 0,
	line_mode 		= 1,
	picture_mode 	= 2,
	blob_mode 		= 3,
} OPEMMVMODE;

typedef struct {
	int16_t Lmin;
	int16_t Lmax;
	int16_t Amin;
	int16_t Amax;
	int16_t Bmin;
	int16_t Bmax;
}__attribute__((packed, aligned(1))) _LineLAB;

#define JPG_MAXSIZE		(1024 * 10)
typedef struct {
	float size;
	uint8_t buff[JPG_MAXSIZE];	
	bool ready_flag;
}__attribute__((packed, aligned(1))) _Jpg;


#endif
